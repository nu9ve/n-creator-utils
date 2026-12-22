import AppKit
import SwiftUI
import Nu9veActionProgress
import Nu9veAgentOffer
import Nu9veSoundUI
import NuMacShell
import NuunCore

/// What decides whether the `processing` window still has a run to show.
private struct ProcessingKey: Equatable {
    let mode: WindowMode
    let stage: FlowRun.Stage?
}

struct WindowRoot: View {
    @Bindable var model: Model

    private var closureSheetVisible: Bool {
        model.showClosure && !model.flowRunHostsPages && model.presentation != .processing
    }

    private var workCopySheet: WorkCopyRequest? {
        model.flowRunHostsPages || model.presentation == .processing ? nil : model.workCopyRequest
    }

    private var noticeSurface: NoticeSurface {
        if model.settingsOwnsNotices { return .settings }
        if workCopySheet != nil { return .workCopy }
        if model.showAccumulations { return .accumulations }
        if closureSheetVisible { return .closure }
        if model.showRelease { return .release }
        if model.presentation == .full && model.route == .home {
            if model.musicReview != nil { return .music }
            if model.homeDiscardReview != nil && !model.homeLightsExpanded && !model.homeLinksExpanded { return .discard }
        }
        return .main
    }

    var body: some View {
        // Skins with their own window draw nüün's bar in the content instead of the toolbar row. Macintosh and
        // Windows 9x put it on their caption, which writes the name once (nu9ve-theme-v1 §8).
        SkinnedWindow(title: "nüün", singleBar: true,
                      bar: { WindowTopBar(model: model) }) {
            VStack(spacing: 0) {
                if let sandbox = model.sandbox {
                    // scripts/sandbox.py: test disks and catalog; never confused with the real ones.
                    Label(String(localized: "Entorno de prueba · discos y catálogo de prueba"), systemImage: "testtube.2")
                        .font(.caption.weight(.semibold)).foregroundStyle(.black)
                        .frame(maxWidth: .infinity).padding(.vertical, 3).background(Color.yellow)
                        .help(sandbox)
                }
                SoundNoticeLine(sounds: .nuun) { model.openSettings?("appearance") }
                if noticeSurface == .main { WindowNotices(model: model) }
                Group {
                    switch model.presentation {
                    case .full: MainView(model: model)
                    case .processing:
                        if model.flowRun != nil { FlowRunProcessing(model: model) } else { MainView(model: model) }
                    case .compact, .selection: IngestFlow(model: model)
                    }
                }
                // The progress window only lives while a run applies (2026-12-07: a conversations copy ended and the
                // window kept «Preparando · Cerrando» with no step): any other state goes back to its window.
                .task(id: ProcessingKey(mode: model.presentation, stage: model.flowRun?.stage)) {
                    if model.presentation == .processing, model.flowRun?.stage != .applying { model.leaveFlowRunProcessing() }
                }
            }
            .environment(\.noticeSurface, noticeSurface)
            .skinSheet(isPresented: $model.showRelease) {
                ReleaseSheet(model: model).windowNotices(model, visible: noticeSurface == .release)
            }
            // Fase 4b: inside the run they are its pages (MainView), not sheets.
            // While the window is `processing` (the copy or the closure applying) the sheet waits, and comes back with
            // its result: its state is the model's.
            .skinSheet(isPresented: Binding(get: { closureSheetVisible },
                                            set: { if model.presentation != .processing { model.showClosure = $0 } })) {
                ProjectClosureSheet(model: model).windowNotices(model, visible: noticeSurface == .closure)
            }
            .skinSheet(isPresented: $model.showAccumulations) {
                AccumulationsSheet(model: model, showNotices: noticeSurface == .accumulations)
            }
            .skinSheet(item: Binding(get: { workCopySheet },
                                     set: { if model.presentation != .processing { model.workCopyRequest = $0 } })) {
                WorkCopySheet(model: model, request: $0).windowNotices(model, visible: noticeSurface == .workCopy)
            }
        }
        // nu9ve-icon-v1 §6: the core's period bars draw it before the name; nüün's own bar draws it itself.
        .windowMark { BrandMark() }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // nu9ve-agent-v1 §3.2: «Funciones de la suite», once, when this Mac has no agent. Below the skin's environment.
        .agentOfferSheet(model.agentOffer)
        .onChange(of: model.agentOffer.phase) { _, phase in if phase == .activated { Task { await model.agentActivated() } } }
        .modifier(CreatorAppearance())
    }
}

struct AppNavigation: View {
    @Bindable var model: Model
    var compact = false
    @Environment(\.creatorPalette) private var palette
    var body: some View {
        HStack(spacing: 2) {
            ForEach(Route.allCases) { route in
                Button {
                    // Inicio again while Luces or Notas rápidas is expanded acts as «back» to the Home overview.
                    if route == .home && model.route == .home { model.homeLightsExpanded = false; model.homeLinksExpanded = false }
                    model.route = route
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: route.symbol)
                        if !compact { Text(route.title) }
                        if route == .home && attention > 0 {
                            Text("\(attention)").font(.caption2.monospacedDigit()).padding(.horizontal, 5)
                                .background(palette.accent, in: palette.pill).foregroundStyle(palette.onAccent)
                        }
                    }
                    .font(.callout.weight(model.route == route ? .semibold : .regular))
                    .padding(.horizontal, compact ? 8 : 10).padding(.vertical, 4)
                    .background(model.route == route ? palette.accentSoft : .clear, in: palette.pill)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(Text(route.title))
                .accessibilityLabel(Text(route.title))
                .accessibilityAddTraits(model.route == route ? .isSelected : [])
            }
        }
        .padding(2)
        .modifier(GlassSurface(shape: palette.pill))
    }
    private var attention: Int { model.cardSuggestions.count + (model.pendingCaptures.isEmpty ? 0 : 1) + model.attentionJobs.count + model.projectClosures.filter { $0["needs_release"].bool }.count }
}

/// Lives in the native toolbar row (next to the window controls), also in fullscreen.
struct WindowTopBar: View {
    @Bindable var model: Model
    @Environment(\.creatorPalette) private var palette
    @State private var measuredCenter: CGFloat = 0
    var body: some View {
        GeometryReader { geometry in
            HStack(spacing: 8) {
                // Macintosh and Windows 9x write the name on their caption: the row does not repeat it.
                if palette.skin != .win9x && palette.skin != .classicMac {
                    HStack(spacing: 6) {
                        BrandMark().frame(width: 14, height: 14).foregroundStyle(palette.accentText)
                        Text(verbatim: palette.skin == .terminal ? "~$ nüün" : "nüün").font(palette.display(14))
                    }
                    .padding(.leading, 8).help(model.message)
                }
                if model.presentation == .full || model.presentation == .processing {
                    Spacer(minLength: 4)
                } else {
                    Text(model.ingestStep.title).font(.callout).foregroundStyle(.secondary).lineLimit(1)
                        .periodPlate()
                    Spacer(minLength: 0)
                }
                HStack(spacing: 8) {
                if model.presentation == .full { TitleBarDisks(model: model, width: geometry.size.width) }
                if model.presentation != .full && model.presentation != .processing {
                    Button("Poner al día…", systemImage: "tray.full") { model.openSaveAll() }
                        .labelStyle(.iconOnly).buttonStyle(.borderless)
                        .help("Poner al día…").accessibilityLabel("Poner al día…")
                        .disabled(model.busy)
                }
                // Size 3 of a long action (nu9ve-interaction-v1 §7): the chip, which opens the compact panel.
                if !model.actionsInView.isEmpty { ActionBarIndicator(model: model) }
                // `processing` has its own Detener; the bar does not repeat it.
                if model.busy && model.presentation != .processing {
                    if model.actionsInView.allSatisfy(\.snapshot.display.isFinished) {
                        Button { model.open(.activity); if model.presentation != .full { model.changeMode?(.full) } } label: { ProgressView().controlSize(.small) }
                            .buttonStyle(.plain).help("Ver actividad")
                    }
                    Button("Cancelar") { model.cancel() }.controlSize(.small)
                } else if model.storageRunning {
                    Button { model.open(.disks); if model.presentation != .full { model.changeMode?(.full) } } label: { ProgressView().controlSize(.small) }
                        .buttonStyle(.plain).help("Analizando disco · ver Discos")
                }
                Button { model.openSettings?("") } label: { Image(systemName: "gearshape") }
                    .buttonStyle(.borderless).help("Ajustes (⌘,)").accessibilityLabel("Ajustes")
                Button {
                    model.toggleWindowMode()
                } label: {
                    Image(systemName: model.presentation == .full ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                }
                .buttonStyle(.borderless)
                .help(model.presentation == .full ? "Vista compacta (⌘\\)" : "Vista completa (⌘\\)")
                }
                .periodPlate()
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
            .background(TitleBarDragArea())
            .background(ToolbarPosition { center in
                if abs(measuredCenter - center) > 0.5 { measuredCenter = center; model.titlebarCenter = center }
            }.allowsHitTesting(false))
            .overlay(alignment: .topLeading) {
                if model.presentation == .full {
                    AppNavigation(model: model, compact: geometry.size.width < 900)
                        .fixedSize().periodClearing().frame(height: geometry.size.height)
                        .position(x: measuredCenter > 0 ? measuredCenter : geometry.size.width / 2, y: geometry.size.height / 2)
                }
            }
        }
    }
}

/// Always in view, next to the other global controls. They give way before the tabs do when the window narrows.
struct TitleBarDisks: View {
    @Environment(\.creatorPalette) private var palette
    @Bindable var model: Model
    let width: CGFloat
    private var showsFree: Bool { width >= 1150 + 160 * CGFloat(model.volumes.count) }
    private var fits: Bool { width >= 950 + 90 * CGFloat(model.volumes.count) }
    var body: some View {
        if fits {
            HStack(spacing: 4) {
                ForEach(model.volumes, id: \.["id"].string) { value in
                    let online = value["online"].bool
                    Button { model.open(.disks) } label: {
                        HStack(spacing: 4) {
                            Image(systemName: online ? "externaldrive.fill" : "externaldrive.badge.xmark").foregroundStyle(online ? palette.success : Color.secondary)
                            Text(value["name"].string).fontWeight(.medium)
                            if showsFree && online && value["free"] != .null {
                                Text(verbatim: bytesLabel(value["free"].double)).foregroundStyle(.secondary).monospacedDigit()
                            }
                        }
                        .font(.caption).lineLimit(1).fixedSize()
                        .padding(.horizontal, 7).padding(.vertical, 3).contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .help(detail(value))
                    .accessibilityLabel(detail(value))
                }
            }
        }
    }
    private func detail(_ value: JSONValue) -> String {
        let role = value["role"].string == "archive" ? String(localized: "Respaldo") : String(localized: "Edición")
        let state = !value["online"].bool ? String(localized: "desconectado") : value["free"] == .null ? String(localized: "conectado") : String(localized: "\(bytesLabel(value["free"].double)) libres")
        return value["name"].string + " · " + role + " · " + state
    }
}

struct MainView: View {
    @Bindable var model: Model
    var body: some View {
        Group {
            switch model.route {
            case .ingest:
                if let run = model.flowRun {
                    if let request = model.workCopyRequest, model.flowRunHostsPages {
                        FlowRunPage(model: model, title: "Copiar al otro disco", close: { model.workCopyRequest = nil }) {
                            WorkCopySheet(model: model, request: request).id(request.id)
                        }
                    } else if model.showClosure, model.flowRunHostsPages {
                        FlowRunPage(model: model, title: "Revisar cierre", close: { model.showClosure = false }) {
                            ProjectClosureSheet(model: model).environment(\.closeSheet, { [weak model] in model?.showClosure = false })
                        }
                    } else if run.preparing { FlowRunChoose(model: model) } else { FlowRunView(model: model) }
                }
                else { IngestFlow(model: model) }
            case .flows: FlowsView(model: model)
            case .library: LibraryShell(model: model)
            case .home: InboxView(model: model)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

enum NoticeSurface {
    case main, settings, release, closure, accumulations, workCopy, music, discard
}

extension EnvironmentValues {
    @Entry var noticeSurface: NoticeSurface = .main
}

extension View {
    func windowNotices(_ model: Model, visible: Bool) -> some View {
        VStack(spacing: 0) {
            if visible { WindowNotices(model: model) }
            self
        }
    }
}

/// The global note and error follow the visible dialog. An agent's note stays verbatim (MCP §2.1).
private struct WindowNotices: View {
    @Bindable var model: Model

    var body: some View {
        if model.showNote != nil || !model.error.isEmpty {
            ViewThatFits(in: .vertical) {
                notices.fixedSize(horizontal: false, vertical: true)
                ScrollView { notices }.scrollBounceBehavior(.basedOnSize)
            }
            .frame(maxHeight: 150)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 12).padding(.top, 8)
        }
    }

    private var notices: some View {
        VStack(spacing: 6) {
            if let note = model.showNote {
                Nu9veBanner(.info, message: String(localized: "Nota del agente: \(note)")) { model.showNote = nil }
            }
            if !model.error.isEmpty {
                Nu9veBanner(.danger, message: model.error) { model.error = "" }
            }
        }
    }
}

struct LibraryShell: View {
    @Bindable var model: Model
    var body: some View {
        VStack(spacing: 0) {
            Picker("Sección", selection: $model.librarySection) {
                ForEach(LibrarySection.allCases) { section in Label(section.title, systemImage: section.symbol).tag(section) }
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize()
            .padding(.top, 8)
            Group {
                switch model.librarySection {
                case .projects: ProjectsView(model: model)
                case .files: LibraryView(model: model)
                case .items: TrayView(model: model)
                case .disks: DisksView(model: model)
                case .controllers: ControllersView(catchup: model.catchupSurface)
                case .activity: ActivityView(model: model)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

struct PageHeader<Trailing: View>: View {
    let title: LocalizedStringKey
    var subtitle: LocalizedStringKey?
    var count: Int? = nil
    @ViewBuilder var trailing: Trailing
    @Environment(\.creatorPalette) private var palette
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Nu9veSectionHeader(title, count: count) { trailing }
                .environment(\.skinHeadingFont, palette.heading(.title2))
            if let subtitle { Text(subtitle).font(.callout).foregroundStyle(.secondary) }
        }
    }
}
extension PageHeader where Trailing == EmptyView {
    init(title: LocalizedStringKey, subtitle: LocalizedStringKey? = nil, count: Int? = nil) {
        self.init(title: title, subtitle: subtitle, count: count) { EmptyView() }
    }
}

struct ActionFooter<Content: View>: View {
    @Environment(\.creatorPalette) private var palette
    let content: Content
    init(@ViewBuilder content: () -> Content) { self.content = content() }
    var body: some View {
        // Its own strip under the content (`actionFooter`): nothing shows behind, above or below it.
        HStack(spacing: 9) { content }
            .padding(.horizontal, 14).padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .modifier(GlassSurface(shape: palette.skin == .glass ? AnyShape(RoundedRectangle(cornerRadius: 16)) : palette.panel))
            .padding(.horizontal, 12).padding(.bottom, 10).padding(.top, 4)
    }
}

extension View {
    /// The page's bottom bar. The page ends where the bar starts: as an inset, its tables and lists went on under the
    /// bar and came out below it (21 dic 2026, the screen catalog).
    func actionFooter<Footer: View>(@ViewBuilder _ footer: () -> Footer) -> some View {
        VStack(spacing: 0) {
            frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top).clipped()
            footer()
        }
    }
}

struct LibraryRow: Identifiable {
    let id: String
    let project: String
    let profile: String
    let kind: String
    let camera: String
    let profileID: String
    let place: String
    let files: Int
    /// The state in the column, which already says «Copia para editar»; `workDetail` is the whole of it.
    let work: String
    let workDetail: String
    @MainActor init(_ asset: JSONValue, model: Model) {
        id = asset["id"].string
        project = asset["project"].string.isEmpty ? asset["projects"].array.first?["title"].string ?? "" : asset["project"].string
        profile = model.profileName(asset["profile"].string)
        profileID = asset["profile"].string
        kind = model.kindLabel(asset["kind"].string)
        camera = asset["camera"].string
        place = [asset["country"].string.uppercased(), asset["city"].string].filter { !$0.isEmpty }.joined(separator: " · ")
        files = asset["paths"].array.count
        work = model.workState(asset["work_delivery_status"].string)
        workDetail = model.workLabel(asset["work_delivery_status"].string)
    }
}

struct LibraryView: View {
    @Bindable var model: Model
    @State private var workFilter = ""
    @State private var order = [KeyPathComparator(\LibraryRow.project)]
    private var rows: [LibraryRow] {
        model.assets.filter { asset in
            (workFilter.isEmpty || asset["work_delivery_status"].string == workFilter)
        }.map { LibraryRow($0, model: model) }.filter { row in
            model.libraryQuery.isEmpty || [row.project, row.profile, row.profileID, row.camera, row.place].contains { $0.localizedCaseInsensitiveContains(model.libraryQuery) }
        }.sorted(using: order)
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            PageHeader(title: "Biblioteca", subtitle: "Respaldos verificados y copias para editar", count: rows.count) {
                if !model.pendingCaptures.isEmpty {
                    Button("\(model.pendingCaptures.count) sesiones Stalker pendientes") { model.route = .home }.buttonStyle(.link)
                }
            }
            HStack {
                TextField("Buscar proyecto, perfil, cámara o lugar", text: $model.libraryQuery).frame(maxWidth: 360)
                Picker("Copias para editar", selection: $workFilter) {
                    Text("Todas").tag("")
                    Text("Pendientes").tag("pending")
                    Text("Listas").tag("ready")
                    Text("Omitidas").tag("skipped")
                }.pickerStyle(.segmented).fixedSize()
                Spacer()
            }
            if model.runningAction == "deliver" {
                ActionProgressScreen(model.actionSnapshot(.action), title: "Copiando desde el respaldo",
                                     note: "Cada archivo se copia desde MEDIA al disco de edición y se verifica contra su huella. Puedes pausar: lo verificado se conserva y se adopta al reintentar.")
            } else {
            Table(rows, selection: $model.selected, sortOrder: $order) {
                TableColumn("Proyecto", value: \.project) { row in Text(row.project).lineLimit(1).truncationMode(.middle).help(row.project) }
                TableColumn("Perfil", value: \.profile).width(min: 60, ideal: 80)
                TableColumn("Tipo", value: \.kind).width(min: 60, ideal: 80)
                TableColumn("Cámara", value: \.camera).width(min: 60, ideal: 100)
                TableColumn("Lugar", value: \.place).width(min: 60, ideal: 120)
                TableColumn("Archivos", value: \.files) { Text("\($0.files)").monospacedDigit() }.width(min: 50, ideal: 60)
                TableColumn("Copia para editar", value: \.work) { row in Text(row.work).lineLimit(1).help(row.workDetail) }
            }
            .modifier(CreatorListSurface())
            .overlay {
                if rows.isEmpty {
                    if model.assets.isEmpty {
                        Nu9veEmptyState("Lo que respaldes desde Ingreso aparecerá aquí.", systemImage: "square.stack",
                                        action: Nu9veInlineAction("Ingreso") { model.route = .ingest })
                    } else {
                        Nu9veEmptyState("Ningún archivo coincide con estos filtros.", systemImage: "line.3.horizontal.decrease.circle")
                    }
                }
            }
            }
        }
        .padding(.horizontal, 20).padding(.top, 14)
        .actionFooter {
            ActionFooter {
                Picker("SSD", selection: $model.work) {
                    Text("Sin SSD").tag("")
                    ForEach(model.volumes.filter { $0["role"].string == "work" }, id: \.["id"].string) { value in
                        Text(value["name"].string + (value["online"].bool ? "" : " · " + String(localized: "desconectado"))).tag(value["id"].string)
                    }
                }.frame(maxWidth: 190)
                Button("Omitir copias") { model.skip() }.disabled(model.selected.isEmpty || model.busy)
                Button("Restaurar…") { model.restoreSelected() }.disabled(model.selected.count != 1 || model.busy)
                Button("Exportar selección…") { model.exportHandoff() }.disabled(model.selected.isEmpty || model.busy)
                Spacer(minLength: 0)
                if model.runningAction == "deliver" { Button("Pausar") { model.client?.cancel() } }
                else if model.busy { ProgressView().controlSize(.small); Text(model.message).font(.caption).lineLimit(1) }
                Button("Copiar al SSD", systemImage: "externaldrive.badge.plus") { model.deliver() }
                    .buttonStyle(Nu9veButtonStyle(prominent: true)).disabled(model.selected.isEmpty || model.work.isEmpty || model.busy)
            }
        }
    }
}

struct ActivityView: View {
    @Bindable var model: Model
    @Environment(\.creatorPalette) private var palette
    @State private var expanded: Set<String> = []
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            PageHeader(title: "Actividad", subtitle: "Operaciones recientes, su estado y lo que requiere atención", count: model.jobs.count) {
                Button("Actualizar", systemImage: "arrow.clockwise") { Task { await model.refresh() } }
            }
            List(model.jobs, id: \.["id"].string) { job in
                let id = job["id"].string
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 10) {
                        JobStatusIcon(state: model.sonyCardFollowup(job) ? "checking_card" : job["state"].string)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(model.jobLabel(job)).font(.callout.weight(.medium))
                            Text(Timestamps.label(job["updated_at"].string)).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        JobActions(model: model, job: job)
                        if model.needsAttention(job) {
                            if job["dismissed"].bool {
                                Button("Volver a avisar") { model.dismissJob(id, dismissed: false) }
                            } else {
                                Button("Descartar aviso") { model.dismissJob(id) }
                                    .help("Deja de avisar en Inicio; la operación sigue aquí")
                            }
                        }
                        Button { if expanded.contains(id) { expanded.remove(id) } else { expanded.insert(id) } } label: {
                            Image(systemName: expanded.contains(id) ? "chevron.up" : "chevron.down")
                        }.buttonStyle(.borderless).help("Detalles")
                    }
                    if model.activeJobID == id, model.busy, let progress = model.jobProgress {
                        JobProgressView(model: model, job: progress)
                    }
                    if job["sony_stage"].string == "originals_reappeared" {
                        let names = job["sony_reappeared"].array.map { URL(fileURLWithPath: $0.string).lastPathComponent }
                        HStack(spacing: 8) {
                            Label(names.prefix(4).joined(separator: ", ") + (names.count > 4 ? "…" : ""), systemImage: "exclamationmark.triangle")
                                .foregroundStyle(palette.warning).lineLimit(1)
                            Spacer()
                            Button("Volver a revisar la SD…") { model.reviewReappeared(job) }
                                .disabled(model.busy || model.reappearedCard(job) == nil)
                                .help(model.reappearedCard(job) == nil ? "Conecta la misma SD para revisarla" : "Prepara un plan nuevo para esta SD; nada se retira hasta aplicarlo")
                        }.font(.caption).padding(.leading, 28)
                    }
                    if expanded.contains(id) {
                        VStack(alignment: .leading, spacing: 3) {
                            if !model.jobDetail(job).isEmpty { Text(model.jobDetail(job)).textSelection(.enabled) }
                            Text("ID: " + id).textSelection(.enabled).foregroundStyle(.secondary)
                            if model.resumable(job) {
                                Button("Copiar comando para reanudar") {
                                    NSPasteboard.general.clearContents()
                                    NSPasteboard.general.setString("nu9ve media resume " + id, forType: .string)
                                }.buttonStyle(.link)
                            }
                        }.font(.caption).padding(.leading, 28)
                    }
                }.padding(.vertical, 4)
            }
            .modifier(CreatorListSurface())
            .overlay { if model.jobs.isEmpty { Nu9veEmptyState("Sin actividad", systemImage: "clock") } }
            if !model.releaseHistory.isEmpty {
                DisclosureGroup("Planes de liberación guardados / reanudar") {
                    ForEach(model.releaseHistory, id: \.["id"].string) { value in
                        Button(value["project"].string + " · " + value["state"].string) {
                            if !value["closure_project_id"].string.isEmpty {
                                model.openProjectClosure(.object(["project_id": value["closure_project_id"], "project": value["project"]]), stored: value)
                            } else { model.releasePlan = value; model.showRelease = true }
                        }.buttonStyle(.link)
                    }
                }
            }
        }
        .padding(.horizontal, 20).padding(.vertical, 14)
    }
}

/// What a person can still do about a job; the same buttons in Inicio and Actividad.
struct JobActions: View {
    let model: Model
    let job: JSONValue
    var body: some View {
        if model.resumable(job) { Button("Reanudar") { model.resume(job["id"].string) }.disabled(model.busy) }
    }
}

struct JobProgressView: View {
    let model: Model
    let job: JSONValue
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Group { if let fraction = model.progressFraction(job) { ProgressView(value: fraction) } else { ProgressView().progressViewStyle(.linear) } }
            Text(model.progressLabel(job)).font(.caption).monospacedDigit().lineLimit(2)
            if job["progress"]["global_fraction"] != .null {
                HStack {
                    Text("Avance global: \(Int(job["progress"]["global_fraction"].double * 100)) %").monospacedDigit()
                    if job["progress"]["eta_seconds"].double > 0 {
                        let minutes = max(1, Int((job["progress"]["eta_seconds"].double / 60).rounded(.up)))
                        Text(job["progress"]["eta_scope"].string == "backup" ? "Respaldo: ~\(minutes) min; después se revisa la liberación" : "Restante aproximado: \(minutes) min")
                    }
                }.font(.caption).foregroundStyle(.secondary)
            }
            let destinations = job["progress"]["destinations"].array.filter { !$0["name"].string.isEmpty }
            if !destinations.isEmpty {
                HStack(spacing: 14) {
                    ForEach(Array(destinations.enumerated()), id: \.offset) { _, destination in
                        Label("\(destination["name"].string) \(Int(destination["files_done"].double))/\(Int(destination["files_total"].double))", systemImage: "externaldrive")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }
}
