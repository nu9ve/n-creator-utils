import NuMacShell
import SwiftUI
import NuunCore

struct JobStatusIcon: View {
    @Environment(\.creatorPalette) private var palette
    let state: String
    var body: some View {
        switch state {
        case "completed", "source_retained", "recovered": Image(systemName: "checkmark.circle.fill").foregroundStyle(palette.success)
        case "failed": Image(systemName: "exclamationmark.octagon.fill").foregroundStyle(palette.danger)
        case "paused", "interrupted", "camera_action_required": Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(palette.warning)
        default: Image(systemName: "arrow.triangle.2.circlepath").foregroundStyle(palette.info)
        }
    }
}

/// Inicio (2026-12-01; two columns since 2026-12-08): no page scroll. The flows and the controls in two columns
/// (HomeColumns). «Poner al día», with the batch button the controller's green presses and «Elegir fuente…», heads
/// the right column since 2026-12-18; there is no footer, save the disks in the compact window (the full one has
/// them in its title bar).
struct InboxView: View {
    @Environment(\.creatorPalette) private var palette
    @Environment(\.noticeSurface) private var noticeSurface
    @Bindable var model: Model
    private var lights: HomeLightsStore { model.homeLights }
    var body: some View {
        GeometryReader { geometry in
            VStack(alignment: .leading, spacing: 12) {
                // Luces and Enlaces expanded take the whole content, without the header or «Poner al día»; their
                // «Volver», Esc or the controller's red go back.
                if model.homeLightsExpanded {
                    HomeLightsSection(store: lights, expanded: $model.homeLightsExpanded, padPanel: model.homeLightPanel)
                        .frame(maxHeight: .infinity, alignment: .top)
                } else if model.homeLinksExpanded {
                    LinksView(model: model, expanded: $model.homeLinksExpanded)
                        .frame(maxHeight: .infinity, alignment: .top)
                } else {
                    PageHeader(title: "Inicio") {
                        HStack(spacing: 10) { LowSpaceNotice(model: model); HomePanelsMenu(workspace: model.homeWorkspace) }
                    }
                    HomeColumns(model: model, workspace: model.homeWorkspace, width: geometry.size.width)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .padding(.horizontal, 20).padding(.top, 14)
        }
        .onExitCommand {
            if model.homeLightsExpanded { model.homeLightsExpanded = false }
            else if model.homeLinksExpanded { model.homeLinksExpanded = false }
        }
        .actionFooter {
            if model.homeLightsExpanded { HomeLightPadStrip(model: model) }
            else if model.presentation == .compact { HomeFooter(model: model) }
        }
        // Names and sizes only, and at most every 15 minutes; never a timer of its own.
        .onAppear { model.checkFinals(); model.saveAllHomeTarget = nil }
        .task { await model.checkConversationUpdates() }
        .task { await model.refreshMusic() }
        .task { await model.loadInternalSpace() }
        .task { await lights.follow() }
        .task { await model.openHomeWorkspace() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            if !model.busy { Task { await model.refreshMusic() } }
            Task { await model.loadInternalSpace() }
        }
        .onDisappear {
            model.conversationUpdateResult = ""
            model.homeLinksExpanded = false
            model.homeLightsExpanded = false
            model.homeDiscardReview = nil
            model.remotePreview = nil
            Task { await model.homeWorkspace.flush() }
        }
        // «Commit…» from the Código panel (18 dic) opens the same sheet as the view.
        .skinSheet(item: $model.codeCommit) { target in CodeCommitSheet(model: model, repo: target.repo) }
        .skinSheet(item: $model.musicReview) {
            MusicBatchSheet(model: model, request: $0).windowNotices(model, visible: noticeSurface == .music)
        }
    }
}

extension Model {
    /// One `statfs` when Inicio opens or nüün comes back to the front; an engine without it shows nothing.
    func loadInternalSpace() async {
        if let read = try? await oneShot("internal_space", [:]) { internalSpace = read }
    }
}

/// This Mac's own disk below the threshold of Acumulados, with what frees it one click away. Quiet above it.
struct LowSpaceNotice: View {
    @Environment(\.creatorPalette) private var palette
    @Bindable var model: Model
    var body: some View {
        let space = model.internalSpace
        if space["almost_full"].bool {
            Button { model.showAccumulations = true } label: {
                Label("Esta Mac: \(bytesLabel(space["free_bytes"].double)) libres", systemImage: "internaldrive")
                    .foregroundStyle(space["index_fits"].bool ? palette.warning : palette.danger).lineLimit(1).fixedSize()
            }
            .buttonStyle(.plain).font(.callout)
            .help(space["index_fits"].bool
                  ? Text("Quedan menos de \(bytesLabel(space["min_free_bytes"].double)). Abre Acumulados para ver qué se puede liberar.")
                  : Text("Tan poco espacio que nüün ya no puede guardar el análisis de discos. Abre Acumulados para ver qué se puede liberar."))
        }
    }
}

/// The compact window's disks with their free space (the full window shows them in its title bar). The source picker
/// and the batch button are in «Poner al día», at the head of the right column (2026-12-18).
struct HomeFooter: View {
    @Environment(\.creatorPalette) private var palette
    @Bindable var model: Model
    var body: some View {
        ActionFooter {
            if model.presentation == .compact {
                ScrollView(.horizontal) {
                    HStack(spacing: 10) {
                        if model.volumes.isEmpty { Text("Sin discos registrados").foregroundStyle(.secondary) }
                        ForEach(model.volumes, id: \.["id"].string) { disk in
                            let online = disk["online"].bool
                            HStack(spacing: 4) {
                                Image(systemName: online ? "externaldrive.fill" : "externaldrive.badge.xmark")
                                    .foregroundStyle(online ? palette.success : Color.secondary)
                                Text(disk["name"].string).fontWeight(.medium)
                                if online && disk["free"] != .null {
                                    Text(verbatim: bytesLabel(disk["free"].double)).foregroundStyle(.secondary).monospacedDigit()
                                } else if !online {
                                    Text("Desconectado").foregroundStyle(.secondary)
                                }
                            }
                            .lineLimit(1).fixedSize()
                        }
                    }.font(.caption)
                }
                .scrollIndicators(.never)
            }
            Spacer(minLength: 8)
            if model.busy { ProgressView().controlSize(.small); Text(model.message).font(.caption).lineLimit(1).frame(maxWidth: 200) }
        }
    }
}

/// A group of related things: a tone of the canvas, never a white card on top of it.
struct Panel: ViewModifier {
    var padding: CGFloat = 12
    @Environment(\.creatorPalette) private var palette
    func body(content: Content) -> some View {
        content.padding(padding).frame(maxWidth: .infinity, alignment: .leading)
            .background(palette.raised.opacity(0.35), in: palette.panel)
    }
}

/// Every library reads as one list, newest first: in Inicio the sessions that fit its share of the column (U8), and
/// the rest on demand. A folder only shows up when there is more than one to prepare.
struct StalkerSection: View {
    @Environment(\.creatorPalette) private var palette
    @Environment(\.noticeSurface) private var noticeSurface
    @Bindable var model: Model
    /// The sessions that fit; nil, all of them.
    var limit: Int? = nil
    /// «Ver las N» lists them all (Inicio scrolls the column then).
    var showAll: Binding<Bool>? = nil
    /// Folded to its header (Inicio's flows column); nil, it does not fold.
    var collapsed: Binding<Bool>? = nil
    private var unassigned: [JSONValue] { model.pendingCaptures.filter { $0["tag"]["name"].string.isEmpty } }
    private var roots: [String] { model.pendingCaptureRoots }
    private var previews: [URL] { model.pendingCaptures.compactMap(model.capturePreviewURL) }
    private var summary: Text? {
        guard !unassigned.isEmpty else { return nil }
        return Text("\(unassigned.count) sin proyecto").foregroundColor(palette.warning)
    }
    /// With another Mac's recordings open, each group has its own line with its label and its button.
    private var grouped: Bool { model.shownRemoteCaptures.contains { model.openRemoteCaptures.contains($0.deviceID) } }
    private var batchButtons: some View {
        ForEach(roots, id: \.self) { root in
            Button(roots.count > 1 ? "Preparar lote · \(URL(fileURLWithPath: root).lastPathComponent) · \(model.pendingSessions(in: root))" : "Preparar lote · \(model.pendingSessions(in: root))") { model.prepareCaptureBatch(root) }
                .controlSize(.small)
        }
    }
    var body: some View {
        let isCollapsed = collapsed?.wrappedValue ?? false
        let split = grouped && !isCollapsed
        VStack(alignment: .leading, spacing: 8) {
            HomeSectionHeader(symbol: "record.circle", title: "Stalker", detail: split ? nil : summary, collapsed: collapsed,
                              count: model.pendingCaptures.isEmpty ? nil : model.pendingCaptures.count,
                              empty: model.pendingCaptures.isEmpty && model.captureError.isEmpty && model.shownRemoteCaptures.isEmpty ? "Sin sesiones pendientes" : nil) {
                if !split { batchButtons }
                // Only while another Mac is here with something finished: next to the batch, never instead of it.
                ForEach(model.shownRemoteCaptures) { device in
                    let open = model.openRemoteCaptures.contains(device.deviceID) && !isCollapsed
                    Button { if open { model.openRemoteCaptures.remove(device.deviceID) } else { model.showRemoteCaptures(device.deviceID) } } label: {
                        Label("Traer \(device.pending.count) de \(device.shownName)", systemImage: open ? "chevron.up" : "square.and.arrow.down")
                    }
                    .controlSize(.small)
                    .help(Text(verbatim: device.summary))
                }
            }
            if !isCollapsed {
                if !model.captureError.isEmpty {
                    Nu9veBanner(.warning, message: model.captureError, action: Nu9veInlineAction("Reintentar") { model.captureChanged([]) })
                }
                if !model.openRemoteCaptures.isEmpty || !model.remoteCaptureError.isEmpty { RemoteCaptureSection(model: model) }
                if split && !model.pendingCaptures.isEmpty {
                    CaptureGroupHeader(title: Text("En esta Mac"), unassigned: unassigned.count) { batchButtons }
                }
                if !model.lastTagged.isEmpty && !unassigned.isEmpty {
                    Button("Usar «\(model.lastTagged)» en las \(unassigned.count) sin proyecto") {
                        model.tagCaptures(unassigned, project: model.lastTagged, country: model.country)
                    }.buttonStyle(.link).font(.callout)
                }
                if !model.pendingCaptures.isEmpty { list }
            }
        }
        .modifier(Panel())
        .quickLookPreview($model.quickLookURL, in: previews)
        .skinSheet(item: $model.remotePreview) { RemotePreviewSheet(preview: $0) }
        .skinSheet(item: $model.homeDiscardReview) { review in
            DiscardCaptureSheet(model: model, review: review.value).windowNotices(model, visible: noticeSurface == .discard)
        }
    }

    private var list: some View {
        let all = showAll?.wrappedValue ?? false
        let captures = all || limit == nil ? model.pendingCaptures : Array(model.pendingCaptures.prefix(max(1, limit ?? 0)))
        return VStack(alignment: .leading, spacing: 0) {
            ForEach(captures, id: \.["path"].string) { value in
                CaptureInboxRow(model: model, capture: value) { review in model.homeDiscardReview = DiscardReview(value: review) }
                    .padding(.vertical, 6)
                Divider()
            }
            if let showAll, let limit, model.pendingCaptures.count > limit {
                Button(showAll.wrappedValue ? "Ver menos" : "Ver las \(model.pendingCaptures.count)") { showAll.wrappedValue.toggle() }
                    .buttonStyle(.link).font(.callout).padding(.top, 6)
            }
        }
    }
}

struct DiscardReview: Identifiable {
    let value: JSONValue
    var id: String { value["path"].string }
}

/// The reasons and the size come from the engine, read right before asking; the bundle goes to the Trash, whole.
struct DiscardCaptureSheet: View {
    @Environment(\.creatorPalette) private var palette
    @Bindable var model: Model
    let review: JSONValue
    @Environment(\.closeSheet) private var dismiss
    private var blockers: [String] { review["blockers"].array.map(\.string) }
    private var warnings: [String] { review["warnings"].array.map(\.string) }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(blockers.isEmpty ? "¿Mover esta sesión a la Papelera?" : "Esta sesión no se puede quitar", systemImage: blockers.isEmpty ? "trash" : "exclamationmark.triangle.fill")
                .font(.headline).foregroundStyle(blockers.isEmpty ? Color.primary : palette.warning)
            Text(review["name"].string).font(.callout.weight(.medium)).lineLimit(2).truncationMode(.middle).textSelection(.enabled)
            Text("\(bytesLabel(review["bytes"].double)) · \(Int(review["tracks"].double)) pistas").font(.caption).foregroundStyle(.secondary)
            if blockers.isEmpty {
                Text("Esta sesión no tiene respaldo. Se mueve completa a la Papelera y puedes restaurarla desde ahí hasta que la vacíes.").font(.callout).fixedSize(horizontal: false, vertical: true)
                if warnings.contains("clipper_unknown") { Label("No se pudo consultar Clipper; revisa que ningún proyecto la use.", systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(palette.warning) }
                if warnings.contains("offline_projects") { Label("Hay proyectos de Clipper desconectados; podrían usarla.", systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(palette.warning) }
            } else {
                ForEach(blockers, id: \.self) { Text($0).font(.caption).textSelection(.enabled) }
            }
            HStack {
                Spacer()
                Button(blockers.isEmpty ? "Cancelar" : "Cerrar") { dismiss() }.keyboardShortcut(.cancelAction)
                if blockers.isEmpty {
                    Button("Mover a la Papelera", role: .destructive) { model.discardCapture(review); dismiss() }
                }
            }
        }.padding(20).frame(width: 420)
    }
}

struct Chip: ViewModifier {
    @Environment(\.creatorPalette) private var palette
    func body(content: Content) -> some View { content.background(palette.raised.opacity(0.5), in: palette.pill) }
}

struct CaptureInboxRow: View {
    @Bindable var model: Model
    let capture: JSONValue
    let onDiscard: (JSONValue) -> Void
    @State private var project = ""
    @State private var country = ""
    @State private var reviewing = false
    @State private var editing = false
    @FocusState private var thumbnailFocused: Bool
    @Environment(\.creatorPalette) private var palette
    private var savedProject: String { capture["tag"]["name"].string }
    private var savedCountry: String { capture["tag"]["country"].string }
    private var title: String { project.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var place: String { country.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var canSave: Bool { !title.isEmpty && !place.isEmpty && (title != savedProject || place != savedCountry) }
    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            if let preview = model.capturePreviewURL(capture) {
                // Like Finder: a click selects, the space bar or a double click looks, and it never opens a player.
                AssetThumbnail(url: preview, height: 63)
                    .frame(width: 112)
                    .overlay { RoundedRectangle(cornerRadius: 6).stroke(thumbnailFocused ? palette.accentText : .clear, lineWidth: 2) }
                    .contentShape(Rectangle())
                    .focusable()
                    .focusEffectDisabled()
                    .focused($thumbnailFocused)
                    .onTapGesture(count: 2) { model.quickLookURL = preview }
                    .onTapGesture { thumbnailFocused = true }
                    .onKeyPress(.space) { model.quickLookURL = model.quickLookURL == nil ? preview : nil; return .handled }
                    .help("Vista rápida: selecciona y pulsa espacio, o doble clic")
            }
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    // The name comes whole first: Stalker writes the date in it, so the date beside it is what gives way.
                    ViewThatFits(in: .horizontal) {
                        heading(captureDate + " · " + captureLength).fixedSize()
                        heading(captureLength).fixedSize()
                        heading(captureLength)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .help(Text(verbatim: name + "\n" + captureDate + " · " + captureLength))
                    if let preview = model.capturePreviewURL(capture) {
                        SquareIconButton("Vista rápida", systemImage: "eye") { model.quickLookURL = preview }
                    }
                    SquareIconButton("Mover a la Papelera…", systemImage: reviewing ? "hourglass" : "trash") {
                        reviewing = true
                        Task {
                            defer { reviewing = false }
                            if let review = await model.reviewDiscard(capture) { onDiscard(review) }
                        }
                    }
                    .disabled(model.busy || reviewing)
                }
                if !savedProject.isEmpty && !editing {
                    assigned
                } else {
                    HStack(alignment: .top, spacing: 6) {
                        // One click on a project assigns it: the same picks, pinned first, as Ingreso and Discos.
                        ProjectPicker(model: model, text: $project,
                                      placeholder: capture["project_hint"]["name"].string.isEmpty || !savedProject.isEmpty ? "Proyecto" : "Proyecto (sugerido)",
                                      prefer: [capture["project_hint"]["name"].string, model.lastTagged].filter { !$0.isEmpty },
                                      chips: 0,
                                      onPick: { value in model.tagCaptures([capture], project: value, country: place.isEmpty ? model.country : place) },
                                      onSubmit: save)
                            .frame(minWidth: 140, maxWidth: 240)
                        TextField("País", text: $country).frame(width: 46).onSubmit(save)
                        SquareIconButton("Guardar", systemImage: "checkmark", action: save).disabled(!canSave)
                        if !savedProject.isEmpty {
                            SquareIconButton("Cancelar", systemImage: "xmark") { project = savedProject; country = savedCountry; editing = false }
                        }
                        Spacer(minLength: 4)
                        Button(canSave ? "Guardar y preparar" : "Preparar") { model.tagCaptures([capture], project: title, country: place, prepare: true) }
                            .controlSize(.small).disabled(title.isEmpty || place.isEmpty)
                    }
                    if savedProject.isEmpty {
                        Text(capture["project_hint"]["name"].string.isEmpty ? "Sin proyecto; asígnalo antes de respaldar" : "Sugerencia del manifiesto; confirma el proyecto")
                            .font(.caption).foregroundStyle(palette.warning)
                    }
                }
            }
        }
        .onAppear {
            project = savedProject.isEmpty ? capture["project_hint"]["name"].string : savedProject
            let saved = savedCountry.isEmpty ? capture["project_hint"]["country"].string : savedCountry
            country = saved.isEmpty ? model.country : saved
        }
        // A bulk assignment or a rename elsewhere must show here, and the engine may normalize what was typed.
        .onChange(of: capture["tag"]) { _, tag in
            if !tag["name"].string.isEmpty { project = tag["name"].string; country = tag["country"].string; editing = false }
        }
    }
    /// Once decided, one line: what it is, a way to change it, and the next step.
    private var assigned: some View {
        HStack(spacing: 8) {
            HStack(spacing: 5) {
                Image(systemName: "tag.fill").font(.caption2)
                Text(verbatim: savedProject).fontWeight(.medium).lineLimit(1)
                if !savedCountry.isEmpty { Text(verbatim: savedCountry.uppercased()).font(.caption2).opacity(0.7) }
            }
            .font(.callout).foregroundStyle(palette.onAccent)
            .padding(.horizontal, 9).padding(.vertical, 4)
            .background(palette.accent, in: palette.pill)
            SquareIconButton("Cambiar proyecto", systemImage: "pencil") { editing = true }
            Spacer(minLength: 8)
            Button("Preparar") { model.tagCaptures([capture], project: savedProject, country: place.isEmpty ? model.country : place, prepare: true) }
                .controlSize(.small)
        }
    }
    private func save() {
        guard canSave else { return }
        model.tagCaptures([capture], project: title, country: place)
    }
    private var name: String { URL(fileURLWithPath: capture["path"].string).lastPathComponent }
    private func heading(_ details: String) -> some View {
        HStack(spacing: 6) {
            Text(verbatim: name).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
            Text(verbatim: details).font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }
    }
    private var captureDate: String {
        let localDate = capture["created_at_local"].string
        return Timestamps.label(localDate.isEmpty ? capture["created_at"].string : localDate)
    }
    private var captureLength: String {
        [durationLabel(capture["duration_seconds"].double), String(localized: "\(Int(capture["track_count"].double)) pistas")]
            .compactMap { $0 }.joined(separator: " · ")
    }
}
