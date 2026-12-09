#if os(macOS)
import Nu9veWorkspace
import SwiftUI
import UniformTypeIdentifiers

// nu9ve-workspace-v1 §6–§7: a whole workspace drawn from a `WorkspaceModel` and the app's registry. Each panel has a
// compact header (its kind's symbol, its title, maximize and close) painted with `MosaicStyle`; its header drags it
// beside another panel or onto it (swap). The focused panel is marked by its frame and for VoiceOver.

/// The open workspace: the maximized panel alone, the tree, or `empty`.
public struct MosaicWorkspaceView<Empty: View>: View {
    @ObservedObject var model: WorkspaceModel
    let registry: PanelRegistry
    let metrics: MosaicMetrics
    let empty: Empty

    public init(model: WorkspaceModel, registry: PanelRegistry, metrics: MosaicMetrics = MosaicMetrics(),
                @ViewBuilder empty: () -> Empty) {
        self.model = model
        self.registry = registry
        self.metrics = metrics
        self.empty = empty()
    }

    public var body: some View {
        Group {
            if let id = model.maximized, model.layout.panel(id) != nil {
                frame(id)
            } else if let root = model.layout.root {
                let layout = model.layout
                MosaicTreeView(
                    root, metrics: metrics, hidden: layout.hiding,
                    minimum: { id in
                        layout.panel(id).map { registry.minimumSize(of: $0, pane: metrics.minimumPane) }
                            ?? CGSize(width: metrics.minimumPane, height: metrics.minimumPane)
                    },
                    foldOrder: registry.foldOrder(layout),
                    onFold: { folded in if model.folded != folded { model.folded = folded } },
                    setFractions: { fractions, path in model.change { $0.setFractions(fractions, at: path) } },
                    panel: frame)
            } else {
                empty
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder private func frame(_ id: String) -> some View {
        if let panel = model.layout.panel(id) {
            PanelFrame(panel: panel, model: model, registry: registry)
        }
    }
}

extension MosaicWorkspaceView where Empty == ContentUnavailableView<Label<Text, Image>, Text?, EmptyView> {
    public init(model: WorkspaceModel, registry: PanelRegistry, metrics: MosaicMetrics = MosaicMetrics()) {
        self.init(model: model, registry: registry, metrics: metrics) {
            ContentUnavailableView("Sin paneles", systemImage: "rectangle.3.group")
        }
    }
}

/// One panel: its header and its renderer's view, in the skin's frame.
struct PanelFrame: View {
    let panel: WorkspacePanel
    @ObservedObject var model: WorkspaceModel
    let registry: PanelRegistry
    @State private var dropEdge: MosaicEdge?
    @State private var size: CGSize = .zero
    private var resolved = ResolvedMosaicStyle()

    init(panel: WorkspacePanel, model: WorkspaceModel, registry: PanelRegistry) {
        self.panel = panel
        self.model = model
        self.registry = registry
    }

    private var isFocused: Bool { model.layout.focused == panel.id }
    private var isMaximized: Bool { model.maximized == panel.id }

    var body: some View {
        let style = resolved.wrappedValue
        let shape = RoundedRectangle(cornerRadius: style.radius, style: .continuous)
        let title = registry.title(of: panel)
        VStack(spacing: 0) {
            header(style, title: title)
            Rectangle().fill(style.line).frame(height: style.lineWidth)
            content.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
        .background(style.surface, in: shape)
        .clipShape(shape)
        .overlay(shape.strokeBorder(isFocused ? style.focus : style.line, lineWidth: isFocused ? 1.5 : style.lineWidth))
        .overlay { dropHint(style) }
        .contentShape(Rectangle())
        .simultaneousGesture(TapGesture().onEnded { model.focus(panel.id) })
        .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
        .onDrop(of: [.text], delegate: PanelFrameDrop(id: panel.id, size: size, model: model, edge: $dropEdge))
        .padding(2)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(verbatim: title))
        .accessibilityAddTraits(isFocused ? .isSelected : [])
    }

    private func header(_ style: MosaicStyle, title: String) -> some View {
        let renderer = registry.renderer(panel.kind)
        return HStack(spacing: 6) {
            Image(systemName: renderer?.symbol ?? "rectangle").foregroundStyle(style.muted)
                .accessibilityHidden(true)
            Text(verbatim: title).font(.callout.weight(.semibold)).foregroundStyle(style.ink).lineLimit(1)
                .help(Text(verbatim: title))
                .frame(minWidth: 48, maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .onDrag { NSItemProvider(object: panel.id as NSString) }
                .layoutPriority(-1)
            HeaderButton(
                symbol: isMaximized ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
                label: isMaximized ? "Restaurar el mosaico" : "Maximizar el panel", color: style.muted
            ) {
                model.maximized = isMaximized ? nil : panel.id
            }
            if renderer?.closable ?? true {
                HeaderButton(symbol: "xmark", label: "Cerrar el panel", color: style.muted) {
                    model.change { $0.remove(panel.id) }
                }
            }
        }
        .padding(.horizontal, 6)
        .frame(height: 28)
        .background(style.header)
    }

    @ViewBuilder private var content: some View {
        if let renderer = registry.renderer(panel.kind) {
            renderer.view(PanelContext(
                panel: panel, isFocused: isFocused, isMaximized: isMaximized,
                update: { [model] next in model.update(next) }))
                .id(panel.id)
        } else {
            ContentUnavailableView("Ninguna vista sabe dibujar este panel", systemImage: "questionmark.square.dashed")
        }
    }

    @ViewBuilder private func dropHint(_ style: MosaicStyle) -> some View {
        if let dropEdge {
            GeometryReader { geo in
                let rect = dropEdge.hintRect(in: geo.size)
                let shape = RoundedRectangle(cornerRadius: style.radius, style: .continuous)
                shape.fill(style.focus.opacity(0.25))
                    .overlay(shape.strokeBorder(style.focus, lineWidth: 1.5))
                    .frame(width: rect.width, height: rect.height)
                    .offset(x: rect.minX, y: rect.minY)
            }
            .allowsHitTesting(false)
        }
    }
}

/// A 22 pt icon button of a header, named for VoiceOver.
private struct HeaderButton: View {
    let symbol: String
    let label: LocalizedStringKey
    let color: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).foregroundStyle(color).frame(width: 22, height: 22).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(Text(label))
        .accessibilityLabel(Text(label))
    }
}

/// A panel's header dropped on another panel: beside it (a side) or in its place (the middle).
@MainActor struct PanelFrameDrop: DropDelegate {
    let id: String
    let size: CGSize
    let model: WorkspaceModel
    @Binding var edge: MosaicEdge?

    func validateDrop(info: DropInfo) -> Bool { info.hasItemsConforming(to: [.text]) }

    func dropEntered(info: DropInfo) { edge = MosaicEdge.at(info.location, in: size) }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        let next = MosaicEdge.at(info.location, in: size)
        if edge != next { edge = next }
        return DropProposal(operation: .move)
    }

    func dropExited(info: DropInfo) { edge = nil }

    func performDrop(info: DropInfo) -> Bool {
        let side = edge ?? MosaicEdge.at(info.location, in: size)
        edge = nil
        guard let provider = info.itemProviders(for: [.text]).first else { return false }
        let target = id
        let model = model
        _ = provider.loadObject(ofClass: NSString.self) { object, _ in
            guard let dragged = object as? String else { return }
            Task { @MainActor in
                guard dragged != target, model.layout.panel(dragged) != nil else { return }
                model.change { _ = $0.move(dragged, to: target, edge: side) }
            }
        }
        return true
    }
}
#endif
