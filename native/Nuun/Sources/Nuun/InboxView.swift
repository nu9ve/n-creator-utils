import SwiftUI
import NuunCore

struct JobStatusIcon: View {
    @Environment(\.creatorPalette) private var palette
    let state: String
    var body: some View {
        switch state {
        case "completed", "source_retained", "recovered": Image(systemName: "checkmark.circle.fill").foregroundStyle(palette.success)
        case "failed": Image(systemName: "exclamationmark.octagon.fill").foregroundStyle(palette.danger)
        case "paused", "camera_action_required": Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(palette.warning)
        default: Image(systemName: "arrow.triangle.2.circlepath").foregroundStyle(palette.info)
        }
    }
}

/// Inicio (2026-12-01): no page scroll. «Poner al día» on top, always in view and as tall as its list needs (up to a
/// share of the window); below, Stalker and the quick access column scroll on their own; the footer keeps the disks
/// and the batch button, which is also what the controller's green presses.
struct InboxView: View {
    @Environment(\.creatorPalette) private var palette
    @Bindable var model: Model
    @State private var linksExpanded = false
    @State private var lightsExpanded = false
    /// Casa / luces: follows the suite agent only while Inicio is on screen; without lights it shows nothing.
    @State private var lights = HomeLightsStore()
    var body: some View {
        GeometryReader { geometry in
            VStack(alignment: .leading, spacing: 12) {
                PageHeader(title: "Inicio")
                ErrorBanner(model: model)
                CatchupPanel(model: model, maxListHeight: max(140, geometry.size.height * 0.36))
                if linksExpanded {
                    LinksView(model: model, expanded: $linksExpanded)
                        .frame(maxHeight: .infinity, alignment: .top)
                } else if lightsExpanded && lights.isVisible {
                    HomeLightsSection(store: lights, expanded: $lightsExpanded)
                        .frame(maxHeight: .infinity, alignment: .top)
                } else {
                    // Side by side from 860 points; narrower, one column that scrolls under the catch-up panel.
                    if geometry.size.width >= 860 {
                        HStack(alignment: .top, spacing: 12) {
                            StalkerSection(model: model)
                                .frame(maxWidth: .infinity, maxHeight: model.pendingCaptures.isEmpty ? nil : .infinity, alignment: .top)
                                .frame(maxHeight: .infinity, alignment: .top)
                            HomeQuickColumn(model: model, linksExpanded: $linksExpanded, lights: lights, lightsExpanded: $lightsExpanded)
                                .frame(width: min(340, geometry.size.width * 0.32))
                                .frame(maxHeight: .infinity, alignment: .top)
                        }
                        .frame(maxHeight: .infinity, alignment: .top)
                    } else {
                        ScrollView {
                            VStack(alignment: .leading, spacing: 12) {
                                StalkerSection(model: model, scrolls: false)
                                HomeQuickColumn(model: model, linksExpanded: $linksExpanded, lights: lights, lightsExpanded: $lightsExpanded, scrolls: false)
                            }
                        }
                        .frame(maxHeight: .infinity, alignment: .top)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .padding(.horizontal, 20).padding(.top, 14)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { HomeFooter(model: model) }
        // Names and sizes only, and at most every 15 minutes; never a timer of its own.
        .onAppear { model.checkFinals(); model.saveAllHomeTarget = nil }
        .task { await model.checkConversationUpdates() }
        .task { await model.refreshMusic() }
        .task { await lights.follow() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            if !model.busy { Task { await model.refreshMusic() } }
        }
        .onDisappear { model.conversationUpdateResult = "" }
        .skinSheet(item: $model.musicReview) { MusicBatchSheet(model: model, request: $0) }
    }
}

/// The disks with their free space, the source picker and «Poner al día» with how many rows it would take.
struct HomeFooter: View {
    @Environment(\.creatorPalette) private var palette
    @Bindable var model: Model
    var body: some View {
        let count = model.saveAllItems.filter(model.saveAllSelectable).count
        ActionFooter {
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
            Spacer(minLength: 8)
            if model.busy { ProgressView().controlSize(.small); Text(model.message).font(.caption).lineLimit(1).frame(maxWidth: 200) }
            Button("Elegir fuente…", systemImage: "folder") { model.chooseSource() }
            Button(model.saveAllPlans.isEmpty ? (count > 0 ? "Poner al día · \(count)" : "Poner al día…") : "Retomar lote…", systemImage: "tray.full") {
                model.openSaveAll()
            }
            .buttonStyle(CreatorButtonStyle(prominent: true))
            .disabled(model.busy)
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

/// Every library reads as one list, newest first: the latest three, and the rest on demand, scrolling inside the panel.
/// A folder only shows up when there is more than one to prepare.
struct StalkerSection: View {
    @Environment(\.creatorPalette) private var palette
    @Bindable var model: Model
    var scrolls = true
    @State private var showAll = false
    @State private var discarding: DiscardReview?
    private let shown = 3
    private var unassigned: [JSONValue] { model.pendingCaptures.filter { $0["tag"]["name"].string.isEmpty } }
    private var roots: [String] { model.pendingCaptureRoots }
    private var previews: [URL] { model.pendingCaptures.compactMap(model.capturePreviewURL) }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                SectionTitle("Stalker")
                if model.pendingCaptures.isEmpty {
                    Text("Sin sesiones pendientes").foregroundStyle(.secondary)
                } else {
                    Text("\(model.pendingCaptures.count) pendientes").foregroundStyle(.secondary)
                    if !unassigned.isEmpty { Text("\(unassigned.count) sin proyecto").foregroundStyle(palette.warning) }
                }
                Spacer()
                ForEach(roots, id: \.self) { root in
                    Button(roots.count > 1 ? "Preparar lote · \(URL(fileURLWithPath: root).lastPathComponent) · \(model.pendingSessions(in: root))" : "Preparar lote · \(model.pendingSessions(in: root))") { model.prepareCaptureBatch(root) }
                        .controlSize(.small)
                }
                SquareIconButton("Actualizar", systemImage: "arrow.clockwise") { model.captureChanged([]) }
            }.lineLimit(1)
            if !model.captureError.isEmpty { Text(model.captureError).font(.caption).foregroundStyle(palette.warning) }
            if !model.lastTagged.isEmpty && !unassigned.isEmpty {
                Button("Usar «\(model.lastTagged)» en las \(unassigned.count) sin proyecto") {
                    model.tagCaptures(unassigned, project: model.lastTagged, country: model.country)
                }.buttonStyle(.link).font(.callout)
            }
            if scrolls && !model.pendingCaptures.isEmpty {
                ScrollView { list }.frame(maxHeight: .infinity)
            } else if !model.pendingCaptures.isEmpty {
                list
            }
        }
        .modifier(Panel())
        .quickLookPreview($model.quickLookURL, in: previews)
        .skinSheet(item: $discarding) { review in DiscardCaptureSheet(model: model, review: review.value) }
    }

    private var list: some View {
        let captures = showAll ? model.pendingCaptures : Array(model.pendingCaptures.prefix(shown))
        return LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(captures, id: \.["path"].string) { value in
                CaptureInboxRow(model: model, capture: value) { review in discarding = DiscardReview(value: review) }
                    .padding(.vertical, 6)
                Divider()
            }
            if model.pendingCaptures.count > shown {
                Button(showAll ? "Ver sólo las últimas \(shown)" : "Ver las \(model.pendingCaptures.count)") { showAll.toggle() }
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
    /// The recent ones to start with; while typing, whatever matches.
    private var suggestions: [JSONValue] {
        guard !title.isEmpty, title != savedProject else { return model.recentProjects }
        return model.recentProjects.filter { $0["project"].string.localizedCaseInsensitiveContains(title) }
    }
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
                    Text(URL(fileURLWithPath: capture["path"].string).lastPathComponent).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                    Text(captureDetails).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    Spacer(minLength: 4)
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
                    HStack(spacing: 6) {
                        TextField(capture["project_hint"]["name"].string.isEmpty || !savedProject.isEmpty ? "Proyecto" : "Proyecto (sugerido)", text: $project)
                            .frame(minWidth: 120, maxWidth: 200).onSubmit(save)
                        TextField("País", text: $country).frame(width: 46).onSubmit(save)
                        // One click assigns: the picks are the same list the other rows and Ingreso see.
                        Menu {
                            ForEach(Array(suggestions.prefix(8)), id: \.["project"].string) { item in
                                let value = item["project"].string
                                Button(value) {
                                    project = value
                                    model.tagCaptures([capture], project: value, country: place.isEmpty ? model.country : place)
                                }
                            }
                        } label: { Image(systemName: "clock.arrow.circlepath") }
                            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                            .disabled(suggestions.isEmpty)
                            .help("Proyectos recientes").accessibilityLabel("Proyectos recientes")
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
    private var captureDetails: String {
        let localDate = capture["created_at_local"].string
        var parts = [Timestamps.label(localDate.isEmpty ? capture["created_at"].string : localDate)]
        if let duration = durationLabel(capture["duration_seconds"].double) { parts.append(duration) }
        parts.append("\(Int(capture["track_count"].double)) pistas")
        return parts.joined(separator: " · ")
    }
}
