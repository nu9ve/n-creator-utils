#if os(macOS)
import Nu9veWorkspace
import SwiftUI

// nu9ve-workspace-v1 §1: the module draws the mosaic and the panels' chrome; what is inside each panel is the app's.
// The app registers one renderer per `kind` and the module asks it for the view of each panel.

/// What a renderer receives for one panel.
public struct PanelContext {
    public let panel: WorkspacePanel
    public let isFocused: Bool
    /// Shown alone (maximized): a renderer may show more.
    public let isMaximized: Bool
    /// Changes this panel (its title or options); the layout is saved as any other change.
    public let update: @MainActor (WorkspacePanel) -> Void

    public init(panel: WorkspacePanel, isFocused: Bool, isMaximized: Bool,
                update: @escaping @MainActor (WorkspacePanel) -> Void) {
        self.panel = panel
        self.isFocused = isFocused
        self.isMaximized = isMaximized
        self.update = update
    }
}

/// One kind of panel: its name and symbol for the header and the menus, and its view.
public struct PanelRenderer {
    public let kind: String
    /// The kind's name, already in the app's language (the title of a panel without one).
    public let title: String
    /// An SF Symbol.
    public let symbol: String
    /// Whether the person can close it (a viewer that must stay can say no).
    public let closable: Bool
    /// The least width and height of a panel of this kind, its header included (§3); nil, the mosaic's
    /// `minimumPane`.
    public let minimumWidth: CGFloat?
    public let minimumHeight: CGFloat?
    /// When the window is too small for every panel, panels of the lowest order fold first (§3 «Plegar»); nil, a
    /// panel of this kind never folds.
    public let foldOrder: Int?
    public let view: @MainActor (PanelContext) -> AnyView

    public init<Content: View>(kind: String, title: String, symbol: String, closable: Bool = true,
                               minimumWidth: CGFloat? = nil, minimumHeight: CGFloat? = nil, foldOrder: Int? = nil,
                               @ViewBuilder view: @escaping @MainActor (PanelContext) -> Content) {
        self.kind = kind
        self.title = title
        self.symbol = symbol
        self.closable = closable
        self.minimumWidth = minimumWidth
        self.minimumHeight = minimumHeight
        self.foldOrder = foldOrder
        self.view = { AnyView(view($0)) }
    }
}

/// The app's renderers by kind.
public struct PanelRegistry {
    public let renderers: [PanelRenderer]

    public init(_ renderers: [PanelRenderer]) {
        self.renderers = renderers
    }

    public func renderer(_ kind: String) -> PanelRenderer? { renderers.first { $0.kind == kind } }

    /// A panel's least size: its kind's, or `pane` on the axes its kind does not set.
    public func minimumSize(of panel: WorkspacePanel, pane: CGFloat) -> CGSize {
        let renderer = renderer(panel.kind)
        return CGSize(width: renderer?.minimumWidth ?? pane, height: renderer?.minimumHeight ?? pane)
    }

    /// The panels of a layout that may fold, in the order they fold: by their kind's `foldOrder`, then in reading
    /// order.
    public func foldOrder(_ layout: PanelLayout) -> [String] {
        let order = layout.root?.panelIds ?? []
        let ranked: [(id: String, rank: Int, place: Int)] = order.enumerated().compactMap { place, id in
            guard let panel = layout.panel(id), let rank = renderer(panel.kind)?.foldOrder else { return nil }
            return (id, rank, place)
        }
        return ranked.sorted { ($0.rank, $0.place) < ($1.rank, $1.place) }.map(\.id)
    }

    /// What the header says: the panel's title, or its kind's.
    public func title(of panel: WorkspacePanel) -> String {
        panel.title.isEmpty ? (renderer(panel.kind)?.title ?? panel.kind) : panel.title
    }
}
#endif
