import NuMacShell
import SwiftUI
import NuunCore
import Nu9veWorkspace
import Nu9veWorkspaceUI

// Inicio below «Poner al día» (2026-12-08): flows on the left, controls on the right, as a nu9ve-workspace-v1 layout
// (HomeWorkspace in NuunCore has the rules). The split between the columns drags like any mosaic divider and is
// saved with the order, the hidden panels and the ones the person folded; a short window folds more, unsaved; a
// narrow one shows one column.

/// The header of every Inicio panel (Stalker, Tandas, Conversaciones, Luces, Enlaces): its symbol and title, a short
/// summary, its actions, and the fold chevron for the panels that fold. Folded, the header is the whole panel.
struct HomeSectionHeader<Actions: View>: View {
    let symbol: String
    let title: LocalizedStringKey
    var detail: Text?
    var collapsed: Binding<Bool>?
    var count: Int? = nil
    var loading = false
    var empty: LocalizedStringKey? = nil
    @ViewBuilder var actions: Actions
    var body: some View {
        HStack(spacing: 6) {
            if let collapsed {
                Button { collapsed.wrappedValue.toggle() } label: {
                    Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold))
                        .rotationEffect(.degrees(collapsed.wrappedValue ? 0 : 90))
                        .frame(width: 14, height: 22).contentShape(Rectangle())
                }
                .buttonStyle(.plain).foregroundStyle(.secondary)
                .help(collapsed.wrappedValue ? Text("Abrir") : Text("Plegar"))
                .accessibilityLabel(collapsed.wrappedValue ? Text("Abrir") : Text("Plegar"))
            }
            if empty == nil { Image(systemName: symbol).foregroundStyle(.secondary).accessibilityHidden(true) }
            Nu9veSectionHeader(title, count: count, loading: loading) {
                HStack(spacing: 6) {
                    if let empty {
                        Nu9veEmptyState(empty, systemImage: symbol, compact: true)
                            .frame(maxWidth: 235).layoutPriority(-1)
                    } else if let detail {
                        detail.font(.caption).foregroundStyle(.secondary).truncationMode(.tail).layoutPriority(-1)
                    }
                    actions
                }
            }
        }
        .lineLimit(1)
        .frame(minHeight: 24)
    }
}

extension Model {
    /// Where Inicio's layout is saved: the app's defaults, or a suite of its own in QA (contract §5).
    static func makeHomeWorkspace() -> WorkspaceModel {
        let qa = CommandLine.arguments.contains { $0.hasPrefix("--qa-") }
        return WorkspaceModel(preset: HomeWorkspace.preset,
                              persistence: DefaultsWorkspaces<PanelLayout>(prefix: HomeWorkspace.prefix,
                                                                           suiteName: qa ? "app.nu9ve.media.qa" : nil))
    }

    /// Opens the saved layout once per launch; one of another shape becomes the preset with the same choices.
    func openHomeWorkspace() async {
        guard homeWorkspace.name.isEmpty else { return }
        await homeWorkspace.open(scope: HomeWorkspace.scope, name: HomeWorkspace.name, preset: HomeWorkspace.preset)
        let adopted = HomeWorkspace.adopted(homeWorkspace.layout)
        if adopted != homeWorkspace.layout { homeWorkspace.change { $0 = adopted } }
    }
}

/// The two columns, or one in a narrow window.
struct HomeColumns: View {
    @Bindable var model: Model
    @ObservedObject var workspace: WorkspaceModel
    let width: CGFloat
    private var lights: HomeLightsStore { model.homeLights }
    private let gap: CGFloat = 12

    var body: some View {
        let columns = HomeWorkspace.columns(workspace.layout)
        if Double(width) < HomeWorkspace.narrowWidth || columns.flows.isEmpty || columns.controls.isEmpty {
            // One column: everything in reading order, scrolling as one.
            ScrollView {
                VStack(alignment: .leading, spacing: gap) {
                    ForEach(columns.flows + columns.controls, id: \.self) { kind in panel(kind, folded: false, fills: false) }
                }
            }
            .frame(maxHeight: .infinity, alignment: .top)
        } else {
            let fraction = HomeWorkspace.flowsFraction(workspace.layout)
            MosaicTreeView(.split(horizontal: true, fractions: [fraction, 1 - fraction],
                                  children: [.panel("flows"), .panel("controls")]),
                           metrics: MosaicMetrics(gap: gap, minimumPane: 300),
                           setFractions: { fractions, _ in workspace.change { $0.setFractions(fractions, at: []) } }) { id in
                column(id == "flows" ? columns.flows : columns.controls)
            }
            .frame(maxHeight: .infinity, alignment: .top)
        }
    }

    /// A column: Stalker open with sessions takes the room left and scrolls inside; otherwise the column scrolls.
    private func column(_ kinds: [HomeWorkspace.Kind]) -> some View {
        GeometryReader { geometry in
            let collapsed = Set(kinds.filter { HomeWorkspace.isCollapsed(workspace.layout, $0.rawValue) })
            let folded = HomeWorkspace.folded(kinds, collapsed: collapsed, height: Double(geometry.size.height))
            let filler = kinds.first { $0 == .stalker && !collapsed.contains($0) && !folded.contains($0) && !model.pendingCaptures.isEmpty }
            if let filler {
                VStack(alignment: .leading, spacing: gap) {
                    ForEach(kinds, id: \.self) { kind in panel(kind, folded: folded.contains(kind), fills: kind == filler) }
                }
                .frame(maxHeight: .infinity, alignment: .top)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: gap) {
                        ForEach(kinds, id: \.self) { kind in panel(kind, folded: folded.contains(kind), fills: false) }
                    }
                }
            }
        }
    }

    @ViewBuilder private func panel(_ kind: HomeWorkspace.Kind, folded: Bool, fills: Bool) -> some View {
        switch kind {
        case .stalker:
            StalkerSection(model: model, scrolls: fills, collapsed: collapse(kind, folded: folded))
                .frame(maxHeight: fills ? .infinity : nil, alignment: .top)
        case .music: MusicQuickPanel(model: model, collapsed: collapse(kind, folded: folded))
        case .conversations: ConversationsQuickPanel(model: model, collapsed: collapse(kind, folded: folded))
        case .lights: HomeLightsSection(store: lights, expanded: $model.homeLightsExpanded, padPanel: model.homeLightPanel)
        case .links: LinksView(model: model, expanded: $model.homeLinksExpanded)
        }
    }

    /// Folded by the person (saved) or by a short window (not saved: opening it waits for room).
    private func collapse(_ kind: HomeWorkspace.Kind, folded: Bool) -> Binding<Bool> {
        Binding(
            get: { folded || HomeWorkspace.isCollapsed(workspace.layout, kind.rawValue) },
            set: { value in
                guard !folded || value else { return }
                workspace.change { $0 = HomeWorkspace.settingCollapsed($0, kind.rawValue, value) }
            })
    }
}

/// Inicio's «Paneles» menu: show or hide each panel, and the preset back (§5 «Restablecer»).
struct HomePanelsMenu: View {
    @ObservedObject var workspace: WorkspaceModel
    var body: some View {
        Menu {
            ForEach(HomeWorkspace.Kind.allCases, id: \.self) { kind in
                Toggle(isOn: Binding(get: { !workspace.layout.hidden.contains(kind.rawValue) },
                                     set: { workspace.setHidden(kind.rawValue, !$0) })) { Text(homePanelName(kind)) }
            }
            Divider()
            Button("Restablecer la disposición") { workspace.reset() }.disabled(workspace.isPreset)
        } label: {
            Label("Paneles", systemImage: "rectangle.split.2x1")
        }
        .menuStyle(.borderlessButton).fixedSize()
        .help("Mostrar u ocultar paneles de Inicio")
    }
}

func homePanelName(_ kind: HomeWorkspace.Kind) -> LocalizedStringKey {
    switch kind {
    case .stalker: "Stalker"
    case .music: "Tandas"
    case .conversations: "Conversaciones"
    case .lights: "Luces"
    case .links: "Notas rápidas"
    }
}
