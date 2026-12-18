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
        case stalker, finals, music, conversations, code, lights, links, devices

        public var isFlow: Bool { ![.lights, .links, .devices].contains(self) }

        /// The least height of the panel open, its header included, before the window folds it (§3).
        public var minimumHeight: Double {
            switch self {
            case .stalker: 200
            case .finals: 80
            case .music: 110
            case .conversations: 80
            case .code: 80
            case .lights: 180
            case .links: 150
            case .devices: 120
            }
        }

        /// Folds first with the lowest order when the window is short; nil, never folds.
        public var foldOrder: Int? {
            switch self {
            case .conversations: 0
            case .music: 1
            case .finals: 2
            case .code: 3
            case .links: 0
            case .devices: 1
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
        let flows = [Kind.stalker, .finals, .music, .conversations, .code].map { MosaicNode.panel($0.rawValue) }
        // Equipos at the foot of the right column (18 dic).
        let controls = [Kind.lights, .links, .devices].map { MosaicNode.panel($0.rawValue) }
        let root = MosaicNode.split(horizontal: true, fractions: [flowsShare, 1 - flowsShare], children: [
            .split(horizontal: false, fractions: [0.32, 0.17, 0.17, 0.17, 0.17], children: flows),
            .split(horizontal: false, fractions: [0.4, 0.3, 0.3], children: controls),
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

    // MARK: - The flows that have something to do (U8, 2026-12-17, asked by the user)
    //
    // Inicio had Stalker as the one panel that filled the column, three sessions and a blank below, and panels with
    // nothing to do still took a row. Now a flow panel with nothing to do goes to one line «Al día» at the foot of the
    // column; the ones with something to do come first by how urgent they are (blocked, then for review, then the ones
    // that prepare on their own) and share the height, each listing the rows that fit.

    /// What a flow panel has to show in Inicio.
    public struct FlowDemand: Equatable, Sendable {
        public let kind: Kind
        /// Nil: nothing to do, the panel is «al día».
        public let status: CatchupChips.Status?
        /// The rows it would list open; zero when folded by the person.
        public let rows: Int
        /// Its height without rows: padding, header, banners.
        public let fixed: Double
        public let rowHeight: Double
        public init(kind: Kind, status: CatchupChips.Status?, rows: Int, fixed: Double, rowHeight: Double) {
            self.kind = kind; self.status = status; self.rows = rows; self.fixed = fixed; self.rowHeight = rowHeight
        }
    }

    /// The height of the «Ver las N» line under a panel that lists fewer rows than it has.
    public static let moreLineHeight: Double = 26
    /// The height of the «Al día» line.
    public static let idleLineHeight: Double = 30

    /// The panels with something to do, the most urgent first; equal ones keep the column's order.
    public static func active(_ demands: [FlowDemand]) -> [FlowDemand] {
        demands.enumerated().filter { $0.element.status != nil }
            .sorted { ($0.element.status!.rawValue, -$0.offset) > ($1.element.status!.rawValue, -$1.offset) }
            .map(\.element)
    }

    /// The panels with nothing to do, in the column's order: the «Al día» line.
    public static func idle(_ demands: [FlowDemand]) -> [Kind] {
        demands.filter { $0.status == nil }.map(\.kind)
    }

    /// How many rows each panel lists in `height`: one row at a time to each panel in turn, the most urgent first,
    /// while the next row fits, so the space goes where there is something to do and no panel is left with a blank.
    /// A panel that lists fewer rows than it has needs room for its «Ver las N» line. Each panel lists at least one
    /// row even when the column is too short; then the column scrolls (`fits` false).
    public static func rowBudget(_ demands: [FlowDemand], height: Double, gap: Double = 12) -> (rows: [Kind: Int], fits: Bool) {
        var rows = Dictionary(uniqueKeysWithValues: demands.map { ($0.kind, 0) })
        func used() -> Double {
            demands.reduce(0) { sum, demand in
                let shown = rows[demand.kind] ?? 0
                let more = shown < demand.rows ? moreLineHeight : 0
                return sum + demand.fixed + Double(shown) * demand.rowHeight + more
            } + gap * Double(max(0, demands.count - 1))
        }
        var progress = true
        while progress {
            progress = false
            for demand in demands where (rows[demand.kind] ?? 0) < demand.rows {
                rows[demand.kind, default: 0] += 1
                if used() <= height { progress = true } else { rows[demand.kind, default: 0] -= 1 }
            }
        }
        for demand in demands where demand.rows > 0 && rows[demand.kind] == 0 { rows[demand.kind] = 1 }
        return (rows, used() <= height)
    }
}
