import Foundation
import Nu9veJSON
import Nu9veWorkspace

// Inicio below «Poner al día» (2026-12-08, asked by the user): two columns, saved as a nu9ve-workspace-v1 layout.
// On the left the flows (Stalker, Tandas, Conversaciones) as panels that fold to one line; on the right the controls
// (Luces, Enlaces) as widgets that expand over the whole content. The layout keeps the order, the share of the two
// columns, the hidden panels and the folded ones (`options.collapsed`, a choice of the person). Panels folded because
// the window is short are not saved (§3 «Plegar»). Each column holds only its own kinds; a narrow window shows one
// column. Pure, so the layout rules are tested without a window.

public enum HomeWorkspace {
    public enum Kind: String, CaseIterable, Sendable {
        case stalker, music, conversations, lights, links

        public var isFlow: Bool { self == .stalker || self == .music || self == .conversations }

        /// The least height of the panel open, its header included, before the window folds it (§3).
        public var minimumHeight: Double {
            switch self {
            case .stalker: 200
            case .music: 110
            case .conversations: 80
            case .lights: 180
            case .links: 150
            }
        }

        /// Folds first with the lowest order when the window is short; nil, never folds.
        public var foldOrder: Int? {
            switch self {
            case .conversations: 0
            case .music: 1
            case .links: 0
            case .stalker, .lights: nil
            }
        }
    }

    /// Where it is saved (§5): `nuun.workspace.v1.home.inicio` in the app's defaults.
    public static let prefix = "nuun.workspace.v1"
    public static let scope = "home"
    public static let name = "inicio"
    /// Under this width the two columns become one.
    public static let narrowWidth: Double = 860
    /// A folded panel: its header line.
    public static let collapsedHeight: Double = 40
    /// The flows' share of the width in the preset.
    public static let flowsShare = 0.62

    /// The preset: flows on the left, controls on the right, every panel open.
    public static var preset: PanelLayout {
        let flows = [Kind.stalker, .music, .conversations].map { MosaicNode.panel($0.rawValue) }
        let controls = [Kind.lights, .links].map { MosaicNode.panel($0.rawValue) }
        let root = MosaicNode.split(horizontal: true, fractions: [flowsShare, 1 - flowsShare], children: [
            .split(horizontal: false, fractions: [0.6, 0.2, 0.2], children: flows),
            .split(horizontal: false, fractions: [0.5, 0.5], children: controls),
        ])
        let panels = Kind.allCases.map { WorkspacePanel(id: $0.rawValue, kind: $0.rawValue) }
        return PanelLayout(root: root, panels: panels, focused: Kind.stalker.rawValue).normalized()
    }

    /// A read layout as Inicio uses it: one panel per kind, each in its column, two columns side by side. One that
    /// does not have that shape (another version of Inicio, a hand edit) gives the preset, keeping which panels
    /// were hidden or folded.
    public static func adopted(_ layout: PanelLayout) -> PanelLayout {
        let kinds = layout.panels.compactMap { Kind(rawValue: $0.kind) }
        let ids = layout.panels.map(\.id)
        let shaped = kinds.count == layout.panels.count && Set(kinds) == Set(Kind.allCases) && kinds.count == Kind.allCases.count
            && zip(kinds, ids).allSatisfy { $0.rawValue == $1 }
        if shaped, case .split(true, let fractions, let children)? = layout.root, children.count == 2,
           children[0].panelIds.allSatisfy({ Kind(rawValue: $0)?.isFlow == true }),
           children[1].panelIds.allSatisfy({ Kind(rawValue: $0)?.isFlow == false }), fractions.count == 2 {
            return layout
        }
        var fresh = preset
        for id in layout.hidden where Kind(rawValue: id) != nil { _ = fresh.setHidden(id, true) }
        for panel in layout.panels where Kind(rawValue: panel.id) != nil && isCollapsed(layout, panel.id) {
            fresh = settingCollapsed(fresh, panel.id, true)
        }
        return fresh
    }

    /// The panels of each column in reading order, hidden ones left out.
    public static func columns(_ layout: PanelLayout) -> (flows: [Kind], controls: [Kind]) {
        let order = (layout.root?.panelIds ?? []).filter { !layout.hidden.contains($0) }.compactMap(Kind.init(rawValue:))
        return (order.filter(\.isFlow), order.filter { !$0.isFlow })
    }

    /// The flows' share of the width.
    public static func flowsFraction(_ layout: PanelLayout) -> Double {
        if case .split(true, let fractions, _)? = layout.root, let first = fractions.first { return first }
        return flowsShare
    }

    public static func isCollapsed(_ layout: PanelLayout, _ id: String) -> Bool {
        layout.panel(id)?.options["collapsed"]?.boolValue ?? false
    }

    /// Folds or opens a panel (the person's choice, saved). Open drops the key, so an open panel writes no options.
    public static func settingCollapsed(_ layout: PanelLayout, _ id: String, _ collapsed: Bool) -> PanelLayout {
        guard let index = layout.panels.firstIndex(where: { $0.id == id }) else { return layout }
        var next = layout
        if collapsed { next.panels[index].options["collapsed"] = .bool(true) }
        else { next.panels[index].options["collapsed"] = nil }
        return next
    }

    /// The open panels of a column the window folds to fit `height` (§3 «Plegar»): by fold order, one at a time and
    /// only until the rest fits. Panels already folded by the person count as one line.
    public static func folded(_ column: [Kind], collapsed: Set<Kind>, height: Double, gap: Double = 12) -> Set<Kind> {
        func needed(_ folded: Set<Kind>) -> Double {
            column.reduce(0) { sum, kind in
                sum + (collapsed.contains(kind) || folded.contains(kind) ? collapsedHeight : kind.minimumHeight)
            } + gap * Double(max(0, column.count - 1))
        }
        let candidates = column.filter { !collapsed.contains($0) && $0.foldOrder != nil }
            .sorted { ($0.foldOrder ?? 0, column.firstIndex(of: $0) ?? 0) < ($1.foldOrder ?? 0, column.firstIndex(of: $1) ?? 0) }
        var folded: Set<Kind> = []
        for kind in candidates where needed(folded) > height { folded.insert(kind) }
        return folded
    }
}
