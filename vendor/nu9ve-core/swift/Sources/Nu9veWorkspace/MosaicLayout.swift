import Foundation

// nu9ve-workspace-v1 §2–§3: what every layout has, whatever the app keeps in each panel. An app with its own panel
// type (its sources, its filters) conforms its layout to `MosaicLayout` and gets the same checks and edits as
// `PanelLayout`, the record this module reads and writes itself.

/// A panel of a layout: what the tree names by `id`. The rest is the app's.
public protocol MosaicPanel {
    var id: String { get }
}

/// A layout: the tree, its panels, the pinned ones, the hidden ones and the focused one (§2).
public protocol MosaicLayout {
    associatedtype Panel: MosaicPanel
    var version: Int { get set }
    var root: MosaicNode? { get set }
    var panels: [Panel] { get set }
    var pinned: [String] { get set }
    /// Panels kept in the tree with their place and share but not drawn (§3 «Ocultos»). A layout that does not keep
    /// them gets none: hiding does nothing there.
    var hidden: [String] { get set }
    var focused: String? { get set }
}

extension MosaicLayout {
    public var hidden: [String] {
        get { [] }
        set {}
    }
}

extension MosaicLayout {
    /// §2: the `version` this module writes.
    public static var currentVersion: Int { 1 }

    public func panel(_ id: String?) -> Panel? {
        guard let id else { return nil }
        return panels.first { $0.id == id }
    }

    /// The focused panel, or the first one.
    public var focusedPanel: Panel? { panel(focused) ?? panels.first }

    /// A free id: `p` and the next number.
    public func nextPanelId() -> String {
        let used = Set(panels.map(\.id))
        var next = (panels.compactMap { $0.id.hasPrefix("p") ? Int($0.id.dropFirst()) : nil }.max() ?? 0) + 1
        while used.contains("p\(next)") { next += 1 }
        return "p\(next)"
    }

    /// §3: unique ids, every panel in the tree and every id of the tree a panel, at most 12, depth within the limit,
    /// version 1.
    public var isValid: Bool {
        let ids = panels.map(\.id)
        guard Set(ids).count == ids.count, ids.count <= MosaicNode.maxPanels, version == Self.currentVersion else {
            return false
        }
        guard let root else { return ids.isEmpty }
        let tree = root.panelIds
        return Set(tree).count == tree.count && Set(tree) == Set(ids) && root.depth <= MosaicNode.maxDepth
    }

    /// §3 «Reparar»: the tree normalized, panels outside it dropped, panels missing from it added at the end,
    /// duplicates and excess removed, pins and focus kept only if present.
    public func normalized() -> Self {
        var out = self
        out.version = Self.currentVersion
        var seen = Set<String>()
        out.panels = panels.filter { seen.insert($0.id).inserted }
        var root = out.root?.normalized()
        let known = Set(out.panels.map(\.id))
        for id in root?.panelIds ?? [] where !known.contains(id) { root = root?.removing(id) }
        for spec in out.panels where !(root?.contains(spec.id) ?? false) {
            if let current = root, let last = current.panelIds.last {
                root = current.inserting(spec.id, beside: last, edge: .bottom)
            } else if root == nil {
                root = .panel(spec.id)
            }
        }
        var order = root?.panelIds ?? []
        if order.count > MosaicNode.maxPanels || (root?.depth ?? 0) > MosaicNode.maxDepth {
            for id in order.dropFirst(MosaicNode.maxPanels) { root = root?.removing(id) }
            while let current = root, current.depth > MosaicNode.maxDepth, let last = current.panelIds.last {
                root = current.removing(last)
            }
            order = root?.panelIds ?? []
        }
        let inTree = Set(order)
        out.root = root
        out.panels = out.panels.filter { inTree.contains($0.id) }
        out.pinned = pinned.filter { inTree.contains($0) }.reduce(into: [String]()) { list, id in
            if !list.contains(id) { list.append(id) }
        }
        var hiding = hidden.filter { inTree.contains($0) }.reduce(into: [String]()) { list, id in
            if !list.contains(id) { list.append(id) }
        }
        // Never every panel hidden: the one in focus (or the first) comes back.
        if !order.isEmpty, hiding.count == order.count {
            let back = focused.flatMap { inTree.contains($0) ? $0 : nil } ?? order[0]
            hiding.removeAll { $0 == back }
        }
        out.hidden = hiding
        let shown = order.filter { !hiding.contains($0) }
        if let focused, shown.contains(focused) {
            out.focused = focused
        } else {
            out.focused = shown.first
        }
        return out
    }

    /// The hidden panels as a set, as the tree's functions take them.
    public var hiding: Set<String> { Set(hidden) }

    /// Whether a panel of the tree is drawn.
    public func isShown(_ id: String) -> Bool { root?.contains(id) == true && !hidden.contains(id) }

    /// Hides or shows a panel (§3 «Ocultos»): it keeps its place and share in the tree. The last panel shown is never
    /// hidden; a hidden panel in focus passes the focus to the next one shown. False when nothing changed (or the
    /// layout does not keep hidden panels).
    @discardableResult
    public mutating func setHidden(_ id: String, _ hide: Bool) -> Bool {
        guard let root, root.contains(id), hidden.contains(id) != hide else { return false }
        if hide {
            let shown = root.shownPanelIds(hiding: hiding)
            guard shown.count > 1 else { return false }
            let next = root.panel(after: id, hiding: hiding)
            hidden.append(id)
            guard hidden.contains(id) else { return false }
            if focused == id || focused == nil { focused = next }
        } else {
            hidden.removeAll { $0 == id }
        }
        return true
    }

    /// Shows a hidden panel, or hides a shown one.
    @discardableResult
    public mutating func toggleHidden(_ id: String) -> Bool { setHidden(id, !hidden.contains(id)) }

    /// Adds a panel beside `target` (or the focused one, or the last), on `edge` or, when that would nest too deep,
    /// across it. False when the layout is full or the id is taken.
    @discardableResult
    public mutating func add(_ spec: Panel, beside target: String? = nil, edge: MosaicEdge = .trailing) -> Bool {
        guard panels.count < MosaicNode.maxPanels, panel(spec.id) == nil else { return false }
        if let root {
            let anchor = target.flatMap { root.contains($0) ? $0 : nil } ?? focused ?? root.panelIds.last
            guard let anchor else { return false }
            let side = root.canSplit(anchor, edge: edge) ? edge : (edge.horizontal ? .bottom : .trailing)
            guard root.canSplit(anchor, edge: side) else { return false }
            self.root = root.inserting(spec.id, beside: anchor, edge: side)
        } else {
            root = .panel(spec.id)
        }
        panels.append(spec)
        focused = spec.id
        return true
    }

    /// Removes a panel from the tree, the list, the pins and the focus.
    public mutating func remove(_ id: String) {
        root = root?.removing(id)
        panels.removeAll { $0.id == id }
        pinned.removeAll { $0 == id }
        hidden.removeAll { $0 == id }
        if let root, root.shownPanelIds(hiding: hiding).isEmpty, let back = root.panelIds.first {
            hidden.removeAll { $0 == back }
        }
        if focused == id { focused = root?.shownPanelIds(hiding: hiding).first }
    }

    /// Moves a panel beside another (or swaps them, with `.center`). False when nothing changed.
    @discardableResult
    public mutating func move(_ id: String, to target: String, edge: MosaicEdge) -> Bool {
        guard let root, root.contains(id), root.contains(target) else { return false }
        let moved = root.moving(id, to: target, edge: edge)
        guard moved != root else { return false }
        self.root = moved
        return true
    }

    /// New fractions for the split at `path`.
    public mutating func setFractions(_ fractions: [Double], at path: [Int]) {
        root = root?.withFractions(fractions, at: path)
    }
}
