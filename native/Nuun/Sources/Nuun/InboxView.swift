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

struct InboxView: View {
    @Environment(\.creatorPalette) private var palette
    @Bindable var model: Model
    @State private var linksExpanded = false
    private var pendingWork: Int { model.assets.filter { $0["work_delivery_status"].string == "pending" }.count }
    var body: some View {
        ScrollViewReader { reader in
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                PageHeader(title: "Inicio") {
                    Button("Elegir fuente…", systemImage: "folder") { model.chooseSource() }
                }
                LinksView(model: model, expanded: $linksExpanded)
                if !linksExpanded {
                    HomeSaveAllHeader(model: model)
                    DownloadBatchesView(model: model)
                    ErrorBanner(model: model)
                    SuiteSuggestionsSection(model: model)
                    if !model.sourceCards.isEmpty {
                        SectionTitle("Tarjetas conectadas")
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 300), spacing: 12, alignment: .top)], alignment: .leading, spacing: 12) {
                            ForEach(model.sourceCards, id: \.["path"].string) { card in CardSuggestion(model: model, card: card) }
                        }
                    }
                    if !model.pendingMissionExports.isEmpty { MissionsSection(model: model).id("missions") }
                    if !model.attentionJobs.isEmpty || pendingWork > 0 {
                        AttentionSection(model: model, pendingWork: pendingWork)
                    }
                    if !model.captureError.isEmpty { Text(model.captureError).font(.caption).foregroundStyle(palette.warning) }
                    if !model.pendingCaptures.isEmpty { StalkerSection(model: model) }
                    FinalsSection(model: model)
                    ProjectClosureReminders(model: model)
                    let archived = model.captureSessions.filter { $0["archived"].bool && $0["status"].string == "completed" }
                    if !archived.isEmpty {
                        DisclosureGroup("\(archived.count) sesiones archivadas con original local") {
                            ForEach(archived, id: \.["path"].string) { value in
                                HStack { Text(URL(fileURLWithPath: value["path"].string).lastPathComponent).font(.caption); Spacer(); Button("Revisar liberar local…") { model.prepareLocalRelease(value) }.disabled(model.archive.isEmpty || model.busy) }
                            }
                        }
                    }
                    if model.sourceCards.isEmpty && model.pendingCaptures.isEmpty && model.attentionJobs.isEmpty && model.visibleSuiteSuggestions.isEmpty &&
                        model.conversationUpdateResult.isEmpty &&
                        model.pendingMissionExports.isEmpty && pendingWork == 0 &&
                        !(model.finals?["groups"].array.contains { $0["pending"].double > 0 || $0["waiting"].double > 0 } ?? false) &&
                        archived.isEmpty && model.suggestedProjectClosures.isEmpty &&
                        !model.projectClosures.contains(where: { $0["needs_release"].bool }) {
                        ContentUnavailableView("Todo al día", systemImage: "checkmark.circle", description: Text("Conecta una SD o termina una sesión de Stalker para verla aquí."))
                            .frame(maxWidth: .infinity)
                    }
                }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 20).padding(.vertical, 14)
        }
        // Names and sizes only, and at most every 15 minutes; never a timer of its own.
        .onAppear { model.checkFinals() }
        .task { await model.checkConversationUpdates() }
        .onDisappear { model.conversationUpdateResult = "" }
        .task(id: model.saveAllHomeTarget) {
            if let target = model.saveAllHomeTarget {
                reader.scrollTo(target, anchor: .top)
                model.saveAllHomeTarget = nil
            }
        }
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

/// Each reminder on its own line, with its action and its own way out.
struct AttentionSection: View {
    @Bindable var model: Model
    let pendingWork: Int
    private let shown = 3
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                SectionTitle("Requiere atención")
                Spacer()
                if model.attentionJobs.count > shown { Button("Ver las \(model.attentionJobs.count) en Actividad") { model.open(.activity) }.buttonStyle(.link).font(.caption) }
            }
            ForEach(Array(model.attentionJobs.prefix(shown)), id: \.["id"].string) { job in
                HStack(spacing: 10) {
                    JobStatusIcon(state: job["state"].string)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(model.jobLabel(job)).font(.callout)
                        Text(Timestamps.label(job["updated_at"].string)).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    JobActions(model: model, job: job)
                    Button { model.dismissJob(job["id"].string) } label: { Image(systemName: "xmark") }
                        .buttonStyle(.borderless).help("Descartar aviso; la operación sigue en Actividad").accessibilityLabel("Descartar aviso")
                }
                Divider()
            }
            if pendingWork > 0 {
                HStack { Label("\(pendingWork) copias para editar pendientes", systemImage: "externaldrive.badge.timemachine"); Spacer(); Button("Abrir biblioteca") { model.open(.files) } }
            }
        }
    }
}

/// Every library reads as one list. A folder only shows up when there is more than one to prepare.
struct StalkerSection: View {
    @Bindable var model: Model
    private var unassigned: [JSONValue] { model.pendingCaptures.filter { $0["tag"]["name"].string.isEmpty } }
    private var roots: [String] { model.pendingCaptureRoots }
    @State private var discarding: DiscardReview?
    private var previews: [URL] { model.pendingCaptures.compactMap(model.capturePreviewURL) }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                SectionTitle("Stalker")
                Text("\(model.pendingCaptures.count) pendientes").foregroundStyle(.secondary)
                Spacer()
                ForEach(roots, id: \.self) { root in
                    Button(roots.count > 1 ? "Preparar lote · \(URL(fileURLWithPath: root).lastPathComponent) · \(model.pendingSessions(in: root))" : "Preparar lote · \(model.pendingSessions(in: root))") { model.prepareCaptureBatch(root) }
                        .buttonStyle(CreatorButtonStyle(prominent: root == roots.first))
                }
                Button { model.captureChanged([]) } label: { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(.borderless).help("Actualizar").accessibilityLabel("Actualizar")
            }
            if !model.lastTagged.isEmpty && !unassigned.isEmpty {
                Button("Usar «\(model.lastTagged)» en las \(unassigned.count) sin proyecto") {
                    model.tagCaptures(unassigned, project: model.lastTagged, country: model.country)
                }.buttonStyle(.link).font(.callout)
            }
            ForEach(model.pendingCaptures, id: \.["path"].string) { value in
                CaptureInboxRow(model: model, capture: value) { review in discarding = DiscardReview(value: review) }
                Divider()
            }
        }
        .quickLookPreview($model.quickLookURL, in: previews)
        .skinSheet(item: $discarding) { review in DiscardCaptureSheet(model: model, review: review.value) }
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

/// Only what is in the published folder is due; what is still waiting to go out lives in Flujos.
struct FinalsSection: View {
    @Environment(\.creatorPalette) private var palette
    @Bindable var model: Model
    private var all: [JSONValue] { model.finals?["groups"].array ?? [] }
    private var groups: [JSONValue] { all.filter { $0["pending"].double > 0 } }
    private var waiting: Int { Int(all.reduce(0) { $0 + $1["waiting"].double }) }
    var body: some View {
        if !groups.isEmpty || waiting > 0 {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    SectionTitle("Finales por respaldar")
                    if !groups.isEmpty { Text(verbatim: bytesLabel(groups.reduce(0) { $0 + $1["pending_bytes"].double })).foregroundStyle(.secondary) }
                    Spacer()
                    if model.finalsChecking { ProgressView().controlSize(.small) }
                    Button { model.checkFinals(force: true) } label: { Image(systemName: "arrow.clockwise") }
                        .buttonStyle(.borderless).help("Comprobar de nuevo").accessibilityLabel("Comprobar de nuevo").disabled(model.finalsChecking || model.busy)
                }
                ForEach(groups, id: \.["folder"].string) { group in
                    DisclosureGroup {
                        VStack(alignment: .leading, spacing: 3) {
                            ForEach(Array(group["files"].array.prefix(30).enumerated()), id: \.offset) { _, file in
                                HStack { Text(file["name"].string).lineLimit(1).truncationMode(.middle); Spacer(); Text(bytesLabel(file["bytes"].double)).foregroundStyle(.secondary) }
                            }
                            if group["pending"].double > 30 { Text("y \(Int(group["pending"].double) - 30) más").foregroundStyle(.secondary) }
                            Button("Mostrar en Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: group["folder"].string)]) }.buttonStyle(.link)
                        }.font(.caption).padding(.top, 4)
                    } label: {
                        HStack(spacing: 8) {
                            Text(model.profileName(group["profile"].string)).font(.callout.weight(.medium))
                            Text(verbatim: "\(Int(group["pending"].double)) · \(bytesLabel(group["pending_bytes"].double))").font(.caption).foregroundStyle(.secondary)
                            if group["published_folder"].string.isEmpty { Text("sin carpeta de publicados").font(.caption).foregroundStyle(palette.warning) }
                            Spacer()
                            Label(group["destination"].string, systemImage: "arrow.right").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            if !group["published_folder"].string.isEmpty {
                                Button("Mover al respaldo…") { model.planFinals(group) }.disabled(model.busy)
                            }
                        }
                    }
                }
                HStack(spacing: 8) {
                    if waiting > 0 { Text("Esperan publicarse y no cuentan aquí: \(waiting)").font(.caption).foregroundStyle(.secondary) }
                    Button("Ver carpetas en Flujos") { model.flowSelection = "finals"; model.route = .flows }.buttonStyle(.link).font(.caption)
                    Spacer()
                }
                Text("Compara nombre y tamaño contra la carpeta del perfil en el respaldo, sin leer contenido. Mover copia y verifica lo publicado y después lo borra del disco de edición; en el plan puedes conservarlo.").font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

struct Chip: ViewModifier {
    @Environment(\.creatorPalette) private var palette
    func body(content: Content) -> some View { content.background(palette.raised.opacity(0.5), in: palette.pill) }
}

/// Touching a card only shows what it holds (thumbnails load as they arrive); nothing is planned or copied.
/// The one button prepares the backup flow; the plan is still reviewed before anything moves.
struct CardSuggestion: View {
    @Environment(\.creatorPalette) private var palette
    @Bindable var model: Model
    let card: JSONValue
    var body: some View {
        let hint = card["hint"], path = card["path"].string
        VStack(alignment: .leading, spacing: 8) {
            Button { model.previewCard(path) } label: {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .top) {
                        Image(systemName: "sdcard.fill").font(.title2).foregroundStyle(palette.warning)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(card["name"].string).font(.headline)
                            Text(model.cardKindLabel(hint) + (hint["capacity_bytes"].double > 0 ? " · " + bytesLabel(hint["used_bytes"].double) + " / " + bytesLabel(hint["capacity_bytes"].double) : ""))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                    }
                    if hint != .null { Label(model.recommendationLabel(hint["recommendation"].string), systemImage: "lightbulb").font(.callout) }
                    if !hint["last_project"].string.isEmpty { Text("Usada antes en: \(hint["last_project"].string)").font(.caption).foregroundStyle(.secondary) }
                }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Ver su contenido; no copia nada")
            .accessibilityHint("Muestra las fotos y videos de la tarjeta")
            HStack {
                Button("Ver contenido", systemImage: "square.grid.2x2") { model.previewCard(path) }
                Spacer()
                Button("Preparar respaldo", systemImage: "arrow.right") { model.prepareCardBackup(path) }
                    .buttonStyle(CreatorButtonStyle(prominent: true))
            }
        }
        .overlay(alignment: .topTrailing) {
            Button { model.eject(path) } label: { Image(systemName: "eject") }.buttonStyle(.borderless)
                .help("Expulsar SD de forma segura").accessibilityLabel("Expulsar SD de forma segura").disabled(model.busy)
        }
        .modifier(Panel())
    }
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
        HStack(alignment: .top, spacing: 12) {
            if let preview = model.capturePreviewURL(capture) {
                // Like Finder: a click selects, the space bar or a double click looks, and it never opens a player.
                AssetThumbnail(url: preview, height: 116)
                    .frame(width: 190)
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
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 6) {
                    Text(URL(fileURLWithPath: capture["path"].string).lastPathComponent).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    if let preview = model.capturePreviewURL(capture) {
                        Button { model.quickLookURL = preview } label: { Image(systemName: "eye") }
                            .buttonStyle(.borderless).help("Vista rápida").accessibilityLabel("Vista rápida")
                    }
                    Button {
                        reviewing = true
                        Task {
                            defer { reviewing = false }
                            if let review = await model.reviewDiscard(capture) { onDiscard(review) }
                        }
                    } label: {
                        if reviewing { ProgressView().controlSize(.small) } else { Image(systemName: "trash") }
                    }
                    .buttonStyle(.borderless).disabled(model.busy || reviewing)
                    .help("Mover a la Papelera…").accessibilityLabel("Mover a la Papelera…")
                }
                Text(captureDetails).font(.caption).foregroundStyle(.secondary)
                if !savedProject.isEmpty && !editing {
                    assigned
                } else {
                    if savedProject.isEmpty {
                        Text(capture["project_hint"]["name"].string.isEmpty ? "Sin proyecto; asígnalo antes de respaldar" : "Sugerencia del manifiesto; confirma el proyecto").font(.caption).foregroundStyle(palette.warning)
                    }
                    HStack(spacing: 7) {
                        TextField("Proyecto", text: $project).frame(maxWidth: 210).onSubmit(save)
                        TextField("País", text: $country).frame(width: 70).onSubmit(save)
                        Button("Guardar", action: save).disabled(!canSave)
                        Button(canSave ? "Guardar y preparar" : "Preparar") { model.tagCaptures([capture], project: title, country: place, prepare: true) }
                            .disabled(title.isEmpty || place.isEmpty)
                        if !savedProject.isEmpty {
                            Button { project = savedProject; country = savedCountry; editing = false } label: { Image(systemName: "xmark") }
                                .buttonStyle(.borderless).help("Cancelar").accessibilityLabel("Cancelar")
                        }
                    }
                    // One click assigns: the picks are the same list the other rows and Ingreso see.
                    RecentProjectChips(projects: suggestions, selection: Binding(get: { savedProject }, set: { value in
                        project = value
                        if value != savedProject { model.tagCaptures([capture], project: value, country: place.isEmpty ? model.country : place) }
                        else { editing = false }
                    }), limit: 5)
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
            Button { editing = true } label: { Image(systemName: "arrow.triangle.2.circlepath") }
                .buttonStyle(.borderless).help("Cambiar proyecto").accessibilityLabel("Cambiar proyecto")
            Spacer(minLength: 8)
            Button("Preparar") { model.tagCaptures([capture], project: savedProject, country: place.isEmpty ? model.country : place, prepare: true) }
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
