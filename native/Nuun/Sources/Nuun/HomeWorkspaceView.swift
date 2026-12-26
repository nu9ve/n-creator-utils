import NuMacShell
import SwiftUI
import NuunCore
import Nu9veWorkspace
import Nu9veWorkspaceUI

// Inicio below «Poner al día» (2026-12-08): flows on the left, controls on the right, as a nu9ve-workspace-v1 layout
// (HomeWorkspace in NuunCore has the rules). The split between the columns drags like any mosaic divider and is
// saved with the order, the hidden panels and the ones the person folded; a short window folds more, unsaved; a
// narrow one shows one column.

/// The header of every Inicio panel (Stalker, Finales, Tandas, Conversaciones, Luces, Enlaces): its symbol and title, a short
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
    @Environment(\.skinMotion) private var motion
    var body: some View {
        HStack(spacing: 6) {
            if let collapsed {
                Button { withAnimation(motion) { collapsed.wrappedValue.toggle() } } label: {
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
    /// The flow panel whose «Ver las N» lists everything; the column scrolls while it does.
    @State private var showingAll: HomeWorkspace.Kind?

    var body: some View {
        let columns = HomeWorkspace.columns(workspace.layout)
        if Double(width) < HomeWorkspace.narrowWidth || columns.flows.isEmpty || columns.controls.isEmpty {
            // One column: the flows with something to do, the «Al día» line and the controls, scrolling as one.
            let demands = columns.flows.map(demand)
            VStack(alignment: .leading, spacing: gap) {
                CatchupPanel(model: model)
                ScrollView {
                    VStack(alignment: .leading, spacing: gap) {
                        ForEach(HomeWorkspace.active(demands), id: \.kind) { flowPanel($0.kind, limit: nil) }
                        idleLine(HomeWorkspace.idle(demands))
                        ForEach(columns.controls, id: \.self) { kind in controlPanel(kind, folded: false) }
                    }
                }
            }
            .frame(maxHeight: .infinity, alignment: .top)
        } else {
            let fraction = HomeWorkspace.flowsFraction(workspace.layout)
            MosaicTreeView(.split(horizontal: true, fractions: [fraction, 1 - fraction],
                                  children: [.panel("flows"), .panel("controls")]),
                           metrics: MosaicMetrics(gap: gap, minimumPane: 300),
                           setFractions: { fractions, _ in workspace.change { $0.setFractions(fractions, at: []) } }) { id in
                if id == "flows" { flowsColumn(columns.flows) } else { controlsColumn(columns.controls) }
            }
            .frame(maxHeight: .infinity, alignment: .top)
        }
    }

    private func demand(_ kind: HomeWorkspace.Kind) -> HomeWorkspace.FlowDemand {
        model.homeFlowDemand(kind, folded: HomeWorkspace.isCollapsed(workspace.layout, kind.rawValue))
    }

    /// The flows (U8, 2026-12-17): the ones with something to do, the most urgent first, share the height and list
    /// the rows that fit; the rest go to one line «Al día» at the foot. The column scrolls only when even one row each
    /// does not fit, or while a panel lists everything.
    private func flowsColumn(_ kinds: [HomeWorkspace.Kind]) -> some View {
        GeometryReader { geometry in
            let demands = kinds.map(demand)
            let active = HomeWorkspace.active(demands)
            let idle = HomeWorkspace.idle(demands)
            let room = Double(geometry.size.height) - (idle.isEmpty ? 0 : HomeWorkspace.idleLineHeight + Double(gap))
            let budget = HomeWorkspace.rowBudget(active, height: room, gap: Double(gap))
            VStack(alignment: .leading, spacing: gap) {
                if budget.fits && showingAll == nil {
                    ForEach(active, id: \.kind) { flowPanel($0.kind, limit: budget.rows[$0.kind]) }
                    Spacer(minLength: 0)
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: gap) {
                            ForEach(active, id: \.kind) { flowPanel($0.kind, limit: budget.rows[$0.kind]) }
                        }
                    }
                }
                idleLine(idle)
            }
            .frame(maxHeight: .infinity, alignment: .top)
        }
    }

    /// The controls under «Poner al día», which heads the column and stays in view (2026-12-18): folded by order when
    /// the window is short, scrolling as one.
    private func controlsColumn(_ kinds: [HomeWorkspace.Kind]) -> some View {
        VStack(alignment: .leading, spacing: gap) {
            CatchupPanel(model: model)
            GeometryReader { geometry in
                let collapsed = Set(kinds.filter { HomeWorkspace.isCollapsed(workspace.layout, $0.rawValue) })
                let folded = HomeWorkspace.folded(kinds, collapsed: collapsed, height: Double(geometry.size.height))
                ScrollView {
                    VStack(alignment: .leading, spacing: gap) {
                        ForEach(kinds, id: \.self) { kind in controlPanel(kind, folded: folded.contains(kind)) }
                    }
                }
            }
        }
    }

    /// «Al día»: the flows with nothing to do, one word each. A click shows the whole panel (its settings, «Respaldar
    /// ahora») in a popover, so nothing they could do is lost.
    @ViewBuilder private func idleLine(_ kinds: [HomeWorkspace.Kind]) -> some View {
        if !kinds.isEmpty {
            HStack(spacing: 10) {
                Label("Al día", systemImage: "checkmark.circle").foregroundStyle(.secondary)
                ForEach(kinds, id: \.self) { kind in
                    HomeIdleButton(title: homePanelName(kind)) { flowPanel(kind, limit: nil, folds: false).frame(width: 400) }
                }
                Spacer(minLength: 0)
            }
            .font(.callout).lineLimit(1)
            .frame(height: CGFloat(HomeWorkspace.idleLineHeight))
        }
    }

    /// A flow panel listing `limit` rows; nil, all. It folds only when opening it shows something more.
    @ViewBuilder private func flowPanel(_ kind: HomeWorkspace.Kind, limit: Int?, folds: Bool = true) -> some View {
        let fold = folds && model.homeFlowDemand(kind, folded: false).rows > 0 ? collapse(kind, folded: false) : nil
        let all = Binding(get: { showingAll == kind }, set: { showingAll = $0 ? kind : nil })
        switch kind {
        case .stalker: StalkerSection(model: model, limit: limit, showAll: all, collapsed: fold)
        case .finals: FinalsQuickPanel(model: model, limit: limit, showAll: all, collapsed: fold)
        case .music: MusicQuickPanel(model: model, limit: limit, showAll: all, collapsed: fold)
        case .conversations: ConversationsQuickPanel(model: model, limit: limit, showAll: all, collapsed: fold)
        case .code: CodeQuickPanel(model: model, limit: limit, showAll: all, collapsed: fold)
        case .lights, .links, .devices: EmptyView()
        }
    }

    @ViewBuilder private func controlPanel(_ kind: HomeWorkspace.Kind, folded: Bool) -> some View {
        switch kind {
        case .lights: HomeLightsSection(store: lights, expanded: $model.homeLightsExpanded, padPanel: model.homeLightPanel)
        case .links: LinksView(model: model, expanded: $model.homeLinksExpanded)
        case .devices: HomeDevicesSection(model: model, collapsed: collapse(.devices, folded: folded))
        case .stalker, .finals, .music, .conversations, .code: EmptyView()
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

/// One flow in the «Al día» line: its name, and its panel in a popover.
struct HomeIdleButton<Content: View>: View {
    let title: LocalizedStringKey
    @ViewBuilder let content: () -> Content
    @State private var open = false
    var body: some View {
        Button(title) { open.toggle() }
            .buttonStyle(.link)
            .popover(isPresented: $open, arrowEdge: .top) { content().padding(6) }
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
    case .finals: "Finales"
    case .music: "Tandas"
    case .conversations: "Conversaciones"
    case .code: "Código"
    case .lights: "Luces"
    case .links: "Notas rápidas"
    case .devices: "Equipos"
    }
}
