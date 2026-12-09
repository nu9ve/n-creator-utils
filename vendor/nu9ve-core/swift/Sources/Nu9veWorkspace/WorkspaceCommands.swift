import Foundation
import Nu9veCommands

// nu9ve-workspace-v1 §6: the mosaic's keyboard as commands of nu9ve-commands-v1. The app adds them to its own
// catalog (so the menu, ⌘/, the controller and the person's own keys all see them) and runs them with
// `MosaicLayout.apply(_:maximized:)`. They change a preference of the app, never the document: level `show`.

/// The mosaic's commands and what each does.
public enum WorkspaceCommand: String, CaseIterable, Sendable {
    case focusNext = "workspace.focus_next"
    case focusPrevious = "workspace.focus_previous"
    case focusLeft = "workspace.focus_left"
    case focusRight = "workspace.focus_right"
    case focusUp = "workspace.focus_up"
    case focusDown = "workspace.focus_down"
    case splitRight = "workspace.split_right"
    case splitDown = "workspace.split_down"
    case closePanel = "workspace.close_panel"
    case toggleMaximize = "workspace.toggle_maximize"
    case equalize = "workspace.equalize"
    case reset = "workspace.reset"

    /// The Spanish title (theme §9: the app translates it in its catalog).
    public var title: String {
        switch self {
        case .focusNext: "Panel siguiente"
        case .focusPrevious: "Panel anterior"
        case .focusLeft: "Ir al panel de la izquierda"
        case .focusRight: "Ir al panel de la derecha"
        case .focusUp: "Ir al panel de arriba"
        case .focusDown: "Ir al panel de abajo"
        case .splitRight: "Dividir a la derecha"
        case .splitDown: "Dividir abajo"
        case .closePanel: "Cerrar el panel"
        case .toggleMaximize: "Maximizar o restaurar el panel"
        case .equalize: "Igualar los paneles"
        case .reset: "Restablecer la disposición"
        }
    }

    /// The keys by default (interaction §1): the person can change them; the app can give others.
    public var keys: String? {
        switch self {
        case .focusNext: "⌃⇥"
        case .focusPrevious: "⌃⇧⇥"
        case .focusLeft: "⌃⌥←"
        case .focusRight: "⌃⌥→"
        case .focusUp: "⌃⌥↑"
        case .focusDown: "⌃⌥↓"
        case .splitRight: nil
        case .splitDown: nil
        case .closePanel: nil
        case .toggleMaximize: "⌃⌥↩"
        case .equalize: nil
        case .reset: nil
        }
    }

    /// Its entry for the app's catalog, in `group` (the app's menu, «Ventana» by default).
    public func command(group: String = "Ventana") -> Command {
        Command(id: rawValue, title: title, group: group, kind: .trigger, level: .show, keys: keys)
    }

    /// The commands the app adds to its catalog, in menu order.
    public static func catalog(group: String = "Ventana") -> [Command] { allCases.map { $0.command(group: group) } }
}

extension MosaicLayout {
    /// Runs a command on the layout (§6). `maximized` is the panel shown alone, a state of the window and not of the
    /// layout; a hidden panel is never maximized. The focus moves only between panels shown: neither hidden nor in
    /// `folded`, the ones the window has no room for now (§3 «Plegar»). `newPanel` makes the copy a split adds (nil: splitting does nothing). `.reset` is the app's: it reads
    /// its preset and asks its store to forget this workspace. False when nothing changed.
    @discardableResult
    public mutating func apply(
        _ command: WorkspaceCommand, maximized: inout String?, folded: Set<String> = [],
        newPanel: ((Panel, String) -> Panel)? = nil
    ) -> Bool {
        let before = (root, panels.map(\.id), focused, maximized)
        let current = focusedPanel?.id
        let hiding = hiding.union(folded)
        switch command {
        case .focusNext, .focusPrevious:
            if let next = root?.panel(after: current, backwards: command == .focusPrevious, hiding: hiding) {
                focused = next
            }
        case .focusLeft, .focusRight, .focusUp, .focusDown:
            let direction: MosaicDirection = switch command {
            case .focusLeft: .left
            case .focusRight: .right
            case .focusUp: .up
            default: .down
            }
            if let current, let next = root?.neighbor(of: current, direction, hiding: hiding) { focused = next }
        case .splitRight, .splitDown:
            guard let current, let spec = panel(current), let newPanel else { break }
            let edge: MosaicEdge = command == .splitRight ? .trailing : .bottom
            guard root?.canSplit(current, edge: edge) == true else { break }
            add(newPanel(spec, nextPanelId()), beside: current, edge: edge)
            maximized = nil
        case .closePanel:
            guard let current else { break }
            if maximized == current { maximized = nil }
            remove(current)
        case .toggleMaximize:
            guard let current else { break }
            maximized = maximized == current ? nil : current
        case .equalize:
            root = root.map(Self.equalized)
        case .reset:
            break
        }
        if maximized.map({ panel($0) == nil || hidden.contains($0) }) == true { maximized = nil }
        if focused != current, maximized != nil, let focused { maximized = focused }
        return before != (root, panels.map(\.id), focused, maximized)
    }

    private static func equalized(_ node: MosaicNode) -> MosaicNode {
        switch node {
        case .panel: return node
        case .split(let horizontal, _, let children):
            return .split(
                horizontal: horizontal, fractions: Array(repeating: 1 / Double(children.count), count: children.count),
                children: children.map(equalized))
        }
    }
}
