import AppKit
import NuMacShell
import SwiftUI
import Nu9veActionProgress
import NuunCore

func bytesLabel(_ value: Double) -> String { ByteCountFormatter.string(fromByteCount: Int64(value), countStyle: .file) }

/// One flow for every window size: the mode only changes density. Each step shows only its
/// decisions; nothing but the planner's real requirements blocks «Revisar plan».
struct IngestFlow: View {
    @Bindable var model: Model
    @State private var inputOptionsExpanded = true
    @FocusState private var projectFocused: Bool
    var compact: Bool { model.presentation != .full }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            StepBar(model: model, compact: compact).padding(.horizontal, compact ? 14 : 20).padding(.vertical, 10)
            if [.source, .content].contains(model.ingestStep) {
                VStack(alignment: .leading, spacing: 10) {
                    if compact {
                        Button { inputOptionsExpanded.toggle() } label: {
                            HStack(spacing: 6) {
                                Image(systemName: inputOptionsExpanded ? "chevron.down" : "chevron.right")
                                    .font(.caption2).foregroundStyle(.secondary).accessibilityHidden(true)
                                if model.source.isEmpty { Text("Fuente y asignación") }
                                else {
                                    Label(model.sourceKind == "stalker" ? "Stalker" : URL(fileURLWithPath: model.source).lastPathComponent,
                                          systemImage: model.sourceKind == "stalker" ? "record.circle" : "externaldrive")
                                }
                            }
                            .font(.callout.weight(.medium)).lineLimit(1)
                            .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                    if !compact || inputOptionsExpanded {
                        SourceStep(model: model, compact: compact, projectFocused: $projectFocused)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Divider()
                    ContentStep(model: model, compact: compact)
                    if compact && !model.source.isEmpty {
                        Divider()
                        ProjectField(model: model, compact: true, projectFocused: $projectFocused)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.horizontal, compact ? 14 : 20).padding(.vertical, 12)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            } else {
                ScrollViewReader { scroll in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 16) {
                            if model.ingestStep == .run { RunStep(model: model) }
                            else {
                                if model.sourceKind != "delivery" {
                                    DestinationsStep(model: model, compact: compact)
                                }
                                ReviewStep(model: model)
                            }
                        }
                        .padding(.horizontal, compact ? 14 : 20).padding(.vertical, 14)
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                    }
                    .onChange(of: model.ingestInputRequest) { _, _ in
                        if model.waitsForMissionExport {
                            scroll.scrollTo("mission-requirement", anchor: .center)
                        }
                    }
                }
                .task(id: model.flowReviewKey) {
                    try? await Task.sleep(for: .milliseconds(350))
                    guard !Task.isCancelled, [.destinations, .review].contains(model.ingestStep), model.plan == nil,
                          !model.busy, model.sourceKind != "delivery" else { return }
                    if !model.contentLoaded && !model.source.isEmpty && !model.discoveryLoading {
                        model.discover()
                    } else if model.canAdvanceIngest && !model.ingestPrimaryImportsMissions {
                        model.reviewPlan()
                    }
                }
            }
        }
        .actionFooter { IngestFooter(model: model) }
        .onChange(of: model.source) { _, path in if compact { inputOptionsExpanded = path.isEmpty } }
        .onChange(of: model.ingestInputRequest) { _, _ in
            if model.source.isEmpty { inputOptionsExpanded = true }
            else if !model.projectIsReady { projectFocused = true }
        }
        .onAppear { if compact { inputOptionsExpanded = model.source.isEmpty } }
    }
}

struct StepBar: View {
    @Bindable var model: Model
    let compact: Bool
    @Environment(\.creatorPalette) private var palette
    private func done(_ step: IngestStep) -> Bool {
        switch step {
        case .source: return !model.source.isEmpty && model.projectIsReady
        case .content: return model.contentLoaded
        case .destinations: return !model.archive.isEmpty
        case .review: return model.plan != nil
        case .run: return model.lastResult != nil
        }
    }
    var body: some View {
        HStack(spacing: 4) {
            ForEach([IngestStep.source, .destinations, .run]) { step in
                let current = model.ingestStep == step || (step == .source && model.ingestStep == .content) || (step == .destinations && model.ingestStep == .review)
                Button { model.goToStep(step) } label: {
                    HStack(spacing: 5) {
                        Image(systemName: done(step) && !current ? "checkmark.circle.fill" : step.symbol)
                            .foregroundStyle(done(step) && !current ? palette.accentText : (current ? palette.ink : palette.muted))
                        Text(step.title).lineLimit(1)
                    }
                    .font(.callout.weight(current ? .semibold : .regular))
                    .padding(.horizontal, 9).padding(.vertical, 5)
                    .background(current ? palette.accentSoft : .clear, in: palette.pill)
                    .contentShape(palette.pill)
                }
                .buttonStyle(.plain)
                .disabled(model.ingestLocked || (step == .destinations && (model.busy || model.ingestPrimaryImportsMissions || (!model.canEnterIngestFlow && model.sourceKind != "delivery")))
                          || (step == .run && model.lastResult == nil && !model.busy))
                if step != .run { Image(systemName: "chevron.compact.right").foregroundStyle(palette.muted.opacity(0.6)) }
            }
        }
        .padding(3)
        .modifier(GlassSurface(shape: palette.pill))
        .frame(maxWidth: .infinity)
    }
}

struct IngestFooter: View {
    @Bindable var model: Model
    var body: some View {
        ActionFooter {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    status(lines: 1).fixedSize(horizontal: true, vertical: false)
                    Spacer(minLength: 0)
                    actionRow
                }
                VStack(alignment: .leading, spacing: 6) {
                    status(lines: 2)
                    ViewThatFits(in: .horizontal) {
                        actionRow
                        VStack(alignment: .trailing, spacing: 8) { actions }.multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity, alignment: .trailing)
                }
            }
        }
    }

    private func status(lines: Int) -> some View {
        HStack(alignment: .center, spacing: 6) {
            if model.busy { ProgressView().controlSize(.small) }
            VStack(alignment: .leading, spacing: 2) {
                Text(model.message).font(.caption).lineLimit(lines)
                if !model.busy, !model.ingestPrimaryImportsMissions, let blocker = model.planBlockers.first,
                   [.source, .content, .destinations].contains(model.ingestStep) {
                    Text(blocker).font(.caption2).foregroundStyle(.secondary).lineLimit(lines)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var actionRow: some View {
        HStack(spacing: 8) { actions }
            .fixedSize(horizontal: true, vertical: false)
    }

    @ViewBuilder private var actions: some View {
        if [.destinations, .review].contains(model.ingestStep) {
            Button("Atrás") { model.ingestControllerStep(.secondary) }.disabled(model.ingestLocked)
        } else if [.source, .content].contains(model.ingestStep) {
            Button("Cerrar") { model.ingestControllerStep(.secondary) }.disabled(model.busy)
        }
        switch model.ingestStep {
        case .source, .content:
            Button(model.ingestPrimaryImportsMissions ? "Incorporar y volver a leer" : "Continuar al flujo",
                   systemImage: model.ingestPrimaryImportsMissions ? "tray.and.arrow.down" : "arrow.right") { model.nextStep() }
                .buttonStyle(Nu9veButtonStyle(prominent: model.canAdvanceIngest))
                .disabled(model.busy || model.discoveryLoading)
                .help(model.ingestPrimaryImportsMissions ? "" : model.planBlockers.first ?? "")
        case .destinations, .review:
            if let plan = model.plan {
                if model.ingestFromSaveAll {
                    Button(model.flowRun != nil ? "Agregar al recorrido" : "Agregar al lote", systemImage: "tray.and.arrow.down") { model.nextStep() }
                        .buttonStyle(Nu9veButtonStyle(prominent: model.canAdvanceIngest)).disabled(!model.canAdvanceIngest)
                } else {
                    if model.presentation == .full {
                        Button("Agregar al lote") { model.addToSaveAll() }.disabled(model.busy || model.saveAllUpdating)
                    }
                    Button(plan["cleanup"].bool || plan["release_stalker_source"].bool ? "Respaldar y liberar origen" : "Respaldar y conservar origen", systemImage: "arrow.right.circle.fill") { model.nextStep() }
                        .buttonStyle(Nu9veButtonStyle(prominent: model.canAdvanceIngest)).disabled(!model.canAdvanceIngest)
                }
            } else {
                Button(model.ingestPrimaryImportsMissions ? "Incorporar y volver a leer" : "Preparar plan",
                       systemImage: model.ingestPrimaryImportsMissions ? "tray.and.arrow.down" : "checklist") { model.nextStep() }
                    .buttonStyle(Nu9veButtonStyle(prominent: model.canAdvanceIngest))
                    .disabled(model.busy || model.discoveryLoading)
                    .help(model.ingestPrimaryImportsMissions ? "" : model.planBlockers.first ?? "")
            }
        case .run:
            if model.lastResult != nil {
                Button("Cerrar") { model.ingestControllerStep(.secondary) }.disabled(model.busy)
                Button("Terminar", systemImage: "checkmark") { model.ingestControllerStep(.primary) }
                    .buttonStyle(Nu9veButtonStyle(prominent: true)).disabled(model.busy)
            } else if model.busy {
                Button("Cancelar") { model.ingestControllerStep(.secondary) }
            } else {
                Button("Nueva ingesta") { model.newIngest() }.buttonStyle(Nu9veButtonStyle(prominent: true))
            }
        }
    }
}

// MARK: Step 1 · source and project

struct SourceStep: View {
    @Bindable var model: Model
    let compact: Bool
    let projectFocused: FocusState<Bool>.Binding
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Nu9veSectionHeader("Fuente")
            if !model.ingestDrafts.isEmpty {
                Menu("Retomar otro ingreso de esta sesión") {
                    ForEach(model.ingestDrafts.keys.sorted(), id: \.self) { path in
                        Button(URL(fileURLWithPath: path).lastPathComponent) { model.restoreIngestDraft(path) }
                    }
                }.fixedSize()
            }
            SourceTiles(model: model, compact: compact)
            StalkerFolderChoice(model: model)
            if !compact {
                Nu9veSectionHeader("Proyecto")
                ProjectField(model: model, compact: false, projectFocused: projectFocused)
            }
            DetailsRow(model: model, compact: compact)
        }.disabled(model.ingestLocked)
    }
}

struct SourceTiles: View {
    @Bindable var model: Model
    let compact: Bool
    @State private var position = ScrollPosition()
    @State private var offset: CGFloat = 0
    @State private var scrollLimit: CGFloat = 0
    var body: some View {
        // One row that scrolls sideways: more sources never push the footer out of the window.
        ScrollViewReader { scroll in
            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: 10) { tiles(width: compact ? 210 : 230) }.padding(.vertical, 1)
            }
            .fixedSize(horizontal: false, vertical: true)
            .scrollPosition($position)
            .onScrollGeometryChange(for: [CGFloat].self) { geometry in
                let offset = geometry.contentOffset.x + geometry.contentInsets.leading
                let limit = geometry.contentSize.width + geometry.contentInsets.leading
                    + geometry.contentInsets.trailing - geometry.containerSize.width
                return [offset, max(0, limit)]
            } action: { _, values in
                offset = values[0]; scrollLimit = values[1]
                var edges: Set<Int> = []
                if offset > 2 { edges.insert(-1) }
                if offset < scrollLimit - 2 { edges.insert(1) }
                if compact && model.sourceScrollEdges != edges { model.sourceScrollEdges = edges }
            }
            .scrollIndicators(.hidden).horizontalScrollHints()
            .onChange(of: model.sourceScrollRequest) { _, _ in
                guard compact else { return }
                let next = min(scrollLimit, max(0, offset + CGFloat(model.sourceScrollDirection) * 220))
                withAnimation(.easeInOut(duration: 0.18)) { position.scrollTo(x: next) }
            }
            .onChange(of: model.source) { _, path in
                if !path.isEmpty { scroll.scrollTo(model.sourceKind == "stalker" ? "stalker" : path) }
            }
            .onAppear {
                if !model.source.isEmpty { scroll.scrollTo(model.sourceKind == "stalker" ? "stalker" : model.source) }
            }
            .onDisappear { if compact { model.sourceScrollEdges = [] } }
            .onChange(of: model.controllerPageFirstSource) { _, path in
                if compact && !path.isEmpty { scroll.scrollTo(path, anchor: .leading) }
            }
        }
        if model.sourceCards.isEmpty && !model.volumes.contains(where: { $0["online"].bool }) {
            Text("Conecta tu disco de respaldo para que nüün sugiera las SD conectadas.").font(.caption).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private func tiles(width: CGFloat) -> some View {
        ForEach(model.ingestCards, id: \.["path"].string) { card in
            cardTile(card).frame(width: width).id(card["path"].string)
        }
        // Stalker only with something to back up (or while it is the source).
        let stalkerSelected = !model.source.isEmpty && model.sourceKind == "stalker" && model.captureRoots.contains(model.source)
        if model.showsStalkerSource {
            SourceTile(selected: stalkerSelected, symbol: "record.circle",
                       title: "Stalker", subtitle: String(localized: "\(model.pendingCaptures.count) sesiones pendientes"), detail: nil, eject: nil) {
                model.selectIngestStalker()
            }.frame(width: width).id("stalker")
        }
        let known = model.sourceCards.contains { $0["path"].string == model.source } || model.captureRoots.contains(model.source)
        if !model.source.isEmpty && !known {
            SourceTile(selected: true, symbol: model.sourceKind == "stalker" ? "record.circle" : "folder.fill", title: URL(fileURLWithPath: model.source).lastPathComponent,
                       subtitle: model.source, detail: nil, eject: nil) {}.frame(width: width)
        }
        // Manual sources are tools, not suggestions: one tile with a menu.
        Menu {
            Button("Carpeta, tarjeta o disco…", systemImage: "folder") { model.chooseSource() }
            Button("Histórico Handycam: organizar MP4 en el archivo…", systemImage: "film.stack") { model.chooseHandycamHistory() }
        } label: {
            SourceTileContent(selected: false, symbol: "folder.badge.plus", title: String(localized: "Otra fuente…"),
                              subtitle: String(localized: "Carpeta, disco o histórico"), detail: nil, compact: compact)
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).buttonStyle(.plain)
        .frame(width: width)
    }

    private func cardTile(_ card: JSONValue) -> some View {
        let hint = card["hint"]
        let subtitle = card["reading"].bool ? String(localized: "Leyendo la tarjeta…")
            : hint == .null ? String(localized: "SD conectada")
            : model.cardKindLabel(hint) + (hint["capacity_bytes"].double > 0 ? " · " + bytesLabel(hint["used_bytes"].double) + " / " + bytesLabel(hint["capacity_bytes"].double) : "")
        // Selection is visible while inspection is pending or has failed.
        return SourceTile(selected: model.source == card["path"].string && model.sourceKind == "card",
                          symbol: "sdcard.fill", title: card["name"].string, subtitle: subtitle,
                          detail: hint == .null ? nil : model.cardRecommendation(hint), compact: compact,
                          eject: card["reading"].bool ? nil : { model.eject(card["path"].string) }) {
            guard !card["reading"].bool else { return }
            model.selectIngestCard(card["path"].string)
        }
    }
}

struct StalkerFolderChoice: View {
    @Bindable var model: Model
    var body: some View {
        if model.sourceKind == "stalker", model.pendingCaptureRoots.count > 1, model.captureRoots.contains(model.source) {
            VStack(alignment: .leading, spacing: 4) {
                SkinTabs("Carpeta", selection: Binding(get: { model.source }, set: { model.prepareSource($0, kind: "stalker") }),
                         tabs: model.pendingCaptureRoots.map { root in
                             SkinTab(root, text: Text(verbatim: URL(fileURLWithPath: root).lastPathComponent), count: model.pendingSessions(in: root))
                         })
                Text("Hay sesiones en varias carpetas; cada una se respalda en su propio plan.").font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

struct SourceTile: View {
    let selected: Bool
    let symbol: String
    let title: String
    let subtitle: String
    let detail: String?
    var compact = false
    let eject: (() -> Void)?
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            SourceTileContent(selected: selected, symbol: symbol, title: title, subtitle: subtitle, detail: detail, compact: compact)
        }
        .buttonStyle(.plain)
        .overlay(alignment: .topTrailing) {
            if let eject {
                Button(action: eject) { Image(systemName: "eject") }.buttonStyle(.borderless).padding(8)
                    .help("Expulsar SD de forma segura").accessibilityLabel("Expulsar SD de forma segura")
            }
        }
    }
}

struct SourceTileContent: View {
    let selected: Bool
    let symbol: String
    let title: String
    let subtitle: String
    let detail: String?
    var compact = false
    @Environment(\.creatorPalette) private var palette
    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: symbol).font(.title2).foregroundStyle(selected ? palette.accentText : palette.muted).frame(width: 28)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.callout.weight(.semibold)).lineLimit(1)
                Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                if let detail {
                    Text(detail).font(.caption2).foregroundStyle(palette.muted)
                        .lineLimit(compact ? 2 : nil).fixedSize(horizontal: false, vertical: !compact)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .frame(maxWidth: .infinity, minHeight: 64, maxHeight: compact ? .infinity : nil, alignment: .topLeading)
        .background(palette.raised.opacity(selected ? 0.6 : 0.35), in: palette.panel)
        .overlay(palette.panel.stroke(selected ? palette.accentText : palette.line.opacity(0.6), lineWidth: selected ? 1.5 : 1))
        .contentShape(palette.panel)
    }
}

struct ProjectField: View {
    @Bindable var model: Model
    let compact: Bool
    let projectFocused: FocusState<Bool>.Binding
    private var hint: JSONValue { model.selectedCard?["hint"] ?? .null }
    private var projectPlaceholder: LocalizedStringKey {
        if model.sourceKind == "stalker" { return "Proyecto para sesiones sin asignar (opcional)" }
        return model.contentLoaded && model.project.isEmpty && model.projectIsReady ? "Proyecto común (opcional)" : "Nombre del proyecto"
    }
    /// The card's last project first, then what this window is working with; pinned ones still lead.
    private var prefer: [String] { [hint["last_project"].string].filter { !$0.isEmpty } + model.contextProjectNames }
    private var input: some View {
        ProjectPickerField(model: model, text: $model.project, focused: projectFocused, placeholder: projectPlaceholder,
                           prefer: prefer, chips: compact ? 0 : 6, large: !compact,
                           onPick: { title in
                               if title == hint["last_project"].string, !hint["last_profile"].string.isEmpty { model.profile = hint["last_profile"].string }
                           },
                           onSubmit: { model.nextStep() })
    }
    var body: some View {
        if compact {
            input
        } else {
            VStack(alignment: .leading, spacing: 8) {
                input
                ProjectNamePreview(model: model, name: model.project)
                let nearby = model.daySuggestions
                if model.project.isEmpty, let first = nearby.first {
                    Button { model.acceptDaySuggestions() } label: {
                        Label(nearby.count == 1 ? "Según Stalker de ese día: \(first.project) · \(first.count) clips"
                              : "Según Stalker de esos días: \(nearby.map(\.project).joined(separator: ", "))", systemImage: "record.circle")
                    }
                    .buttonStyle(.link).font(.caption).lineLimit(1)
                    .help(Text(verbatim: nearby.map { "\($0.project) · \($0.count)" }.joined(separator: "\n")))
                }
                if model.project.isEmpty, !hint["last_project"].string.isEmpty {
                    Button("Usado antes con esta tarjeta: \(hint["last_project"].string)") {
                        model.project = hint["last_project"].string
                        if !hint["last_profile"].string.isEmpty { model.profile = hint["last_profile"].string }
                    }.buttonStyle(.link).font(.caption)
                } else if model.project.isEmpty, !model.lastProject.isEmpty, model.sourceKind != "stalker" {
                    Button("Último proyecto: \(model.lastProject)") { model.project = model.lastProject }.buttonStyle(.link).font(.caption)
                }
                if model.sourceKind == "stalker" {
                    Text("Cada sesión conserva su proyecto; éste sólo completa las que no tengan uno. Puedes asignarlas en Contenido.").font(.caption).foregroundStyle(.secondary)
                } else if model.contentLoaded && Set(model.units.map(\.project).filter { !$0.isEmpty }).count > 0 {
                    Text("Algunas unidades tienen su propio proyecto; éste completa las demás.").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }
}

struct DetailsRow: View {
    @Bindable var model: Model
    let compact: Bool
    var body: some View {
        HStack(spacing: 10) {
            ProfilePicker(model: model)
            TextField("País", text: $model.country).frame(width: 52).help("País")
            TextField("Ciudad", text: $model.city).frame(maxWidth: compact ? 120 : 180).help("Ciudad")
            Spacer(minLength: 0)
        }
    }
}

struct ProfilePicker: View {
    @Bindable var model: Model
    var body: some View {
        Menu {
            ForEach(model.profiles, id: \.["id"].string) { value in
                Button(value["name"].string + " · " + value["raw_dir"].string) { model.selectProfile(value["id"].string) }
            }
            if model.profiles.isEmpty { Text("Sin perfiles guardados") }
            Divider()
            Button("Administrar perfiles…") { model.openSettings?("profiles") }
        } label: { Label(model.profileName(model.profile), systemImage: "person.crop.square").lineLimit(1) }
        .fixedSize()
        .help("Perfil creativo y espacio de trabajo")
    }
}

extension Model {
    /// The ID stays in folders and receipts; people read the name they gave it.
    func profileName(_ id: String) -> String {
        let name = profiles.first { $0["id"].string == id }?["name"].string ?? ""
        return name.isEmpty ? id : name
    }
    func selectProfile(_ id: String) {
        profile = id
        if let value = profiles.first(where: { $0["id"].string == id }) {
            if !value["work"].string.isEmpty { work = value["work"].string }
            if !value["archive"].string.isEmpty { archive = value["archive"].string }
        }
    }
    var cardBytes: Double {
        if contentLoaded { return units.reduce(0) { $0 + $1.bytes } }
        return selectedCard?["hint"]["used_bytes"].double ?? 0
    }
    /// Shown before planning; the planner still checks real space and reservations.
    var spaceWarnings: [String] {
        let all = cardBytes
        guard all > 0 else { return [] }
        // What the flow's filter leaves out takes no room on the editing disk.
        let filtered = ingestFilter.map { filter in units.filter { !filter.passes($0.paths) }.reduce(0) { $0 + $1.bytes } } ?? 0
        var result: [String] = []
        for (id, needed) in [(archive, all), (noWork ? "" : work, max(0, all - filtered))] where !id.isEmpty {
            guard let target = volume(id), target["online"].bool, target["free"] != .null else { continue }
            if target["free"].double < needed {
                result.append(String(localized: "\(target["name"].string) tiene \(bytesLabel(target["free"].double)) libres; el lote ocupa \(bytesLabel(needed))"))
            }
        }
        return result
    }
}

struct DestinationSummary: View {
    @Bindable var model: Model
    @Environment(\.creatorPalette) private var palette
    private func name(_ id: String) -> String {
        guard let value = model.volume(id) else { return String(localized: "sin elegir") }
        return value["name"].string + (value["online"].bool ? "" : " · " + String(localized: "desconectado"))
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Nu9veSectionHeader("Destinos")
                Spacer()
                Button("Cambiar") { model.nextStep() }.buttonStyle(.link)
            }
            VStack(alignment: .leading, spacing: 4) {
                Label("Respaldo: \(name(model.archive))", systemImage: "externaldrive.fill")
                Label(model.copyChoice == "none" ? String(localized: "Sin copia para editar") : String(localized: "Editar en \(name(model.work)) · \(model.ingestFilter.map(Model.filterLabel) ?? (model.copyChoice == "all" ? String(localized: "todo el lote") : String(localized: "elegidos")))"), systemImage: "externaldrive")
                if model.selectedCard != nil {
                    Label(model.cleanup ? String(localized: "Limpiar la SD después de verificar") : String(localized: "Conservar la SD"), systemImage: model.cleanup ? "sparkles" : "lock")
                }
                ForEach(model.spaceWarnings, id: \.self) { Label($0, systemImage: "exclamationmark.triangle").foregroundStyle(palette.warning) }
            }
            .font(.callout)
            .padding(10).frame(maxWidth: .infinity, alignment: .leading)
            .background(palette.raised.opacity(0.35), in: palette.panel)
        }
    }
}

// MARK: Step 2 · content

struct ContentStep: View {
    @Environment(\.creatorPalette) private var palette
    @Bindable var model: Model
    let compact: Bool
    @State private var assignmentOpen = false
    /// Mission chips first: they are the decision on a drone card. A type chip that repeats «Principal» is hidden.
    private let filters: [(String, LocalizedStringKey, String)] = [("", "Principal", "square.grid.2x2"),
        ("mission", "De misión", "map"), ("pending_export", "Esperan export", "clock.badge.questionmark"), ("no_mission", "Sin misión", "photo.on.rectangle"),
        ("likely_unregistered", "Parecen de misión", "scope"), ("discarded", "Descartadas", "trash"),
        ("video", "Videos", "film"), ("image", "Fotos", "photo"),
        ("raw_image", "RAW", "camera.aperture"), ("audio", "Audio", "waveform"), ("drone", "Dron", "airplane"), ("360", "360°", "view.360"),
        ("stalker", "Stalker", "record.circle"), ("support", "Auxiliares", "doc"), ("other", "Otros archivos", "doc.badge.questionmark"),
        ("dji", "DJI sin clasificar", "questionmark.circle")]
    private func count(_ key: String) -> Int {
        switch key {
        case "": return model.units.filter { !$0.isSupport }.count
        case "all": return model.units.count
        case "dji": return model.units.filter(\.needsCameraReview).count
        case "mission": return model.units.filter { $0.missionState == "matched" }.count
        case "no_mission": return model.units.filter { $0.missionState == "none" }.count
        case "pending_export": return model.units.filter { $0.missionState == "pending_export" }.count
        case "likely_unregistered": return model.units.filter { $0.missionState == "none" && $0.missionLikely }.count
        case "discarded": return model.units.filter(\.discard).count
        default: return model.units.filter { $0.displayCategory == key }.count
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
                ScrollView(.horizontal) {
                    HStack(spacing: 6) {
                        ForEach(filters, id: \.0) { key, label, symbol in
                            let total = count(key)
                            let mission = ["mission", "no_mission", "pending_export", "likely_unregistered", "discarded", "dji"].contains(key)
                            if key.isEmpty || total > 0 && (mission || total != count("")) || model.typeFilter == key {
                                Button { model.typeFilter = key; model.gridSelection = [] } label: {
                                    Label { Text(label) + Text(" \(total)").foregroundStyle(.secondary) } icon: { Image(systemName: symbol) }
                                }
                                .buttonStyle(Nu9veButtonStyle(prominent: model.typeFilter == key)).controlSize(.small)
                            }
                        }
                    }
                }.scrollIndicators(.hidden)
                Spacer(minLength: 0)
                if model.unitDays.count > 1 {
                    Menu {
                        Button("Todas las fechas") { model.dayFilter = "" }
                        ForEach(model.unitDays, id: \.0) { day, total in Button("\(day) · \(total)") { model.dayFilter = day; model.gridSelection = [] } }
                    } label: { Label(model.dayFilter.isEmpty ? String(localized: "Fecha") : model.dayFilter, systemImage: "calendar") }
                        .fixedSize().controlSize(.small)
                }
                if model.unitSessions.count > 1 {
                    Menu {
                        Button("Todas las sesiones") { model.sessionFilter = "" }
                        ForEach(model.unitSessions, id: \.0) { plan, total in Button("\(plan) · \(total)") { model.sessionFilter = plan; model.gridSelection = [] } }
                    } label: { Label(model.sessionFilter.isEmpty ? String(localized: "Sesión") : model.sessionFilter, systemImage: "map") }
                        .fixedSize().controlSize(.small)
                }
                Text(bytesLabel(model.visibleUnits.reduce(0) { $0 + $1.bytes })).font(.caption).foregroundStyle(.secondary)
                Button(model.units.isEmpty ? "Inspeccionar" : "Actualizar", systemImage: "arrow.clockwise") { model.discover() }
                    .disabled(model.source.isEmpty || model.discoveryLoading).controlSize(.small)
            }
            let support = model.units.filter(\.isSupport)
            if !support.isEmpty && model.typeFilter != "support" && model.typeFilter != "all" {
                Text("Datos de cámara incluidos en el respaldo: \(support.reduce(0) { $0 + $1.paths.count }) archivos").font(.caption).foregroundStyle(.secondary)
            }
            // Stay outside the preview scroll view so the mission gate remains in view.
            ContentMissionBanner(model: model).fixedSize(horizontal: false, vertical: true)
            if model.typeFilter == "likely_unregistered", let flowProject = model.visibleUnits.first?.missionFlowProject, !flowProject.isEmpty {
                // Nadir at flight height but no record in the registry (e.g. flown before the app exported).
                HStack {
                    Text("Sin registro de misión, pero son nadir a altura de vuelo.").font(.caption).foregroundStyle(.secondary)
                    Button("Usar «\(flowProject)» en las \(model.visibleUnits.count)") {
                        let ids = Set(model.visibleUnits.map(\.id))
                        for index in model.units.indices where ids.contains(model.units[index].id) { model.units[index].project = flowProject }
                    }.buttonStyle(.link).font(.caption)
                }
            }
            if model.discoveryLoading { HStack { ProgressView().controlSize(.small); Text("Leyendo archivos… Las miniaturas se cargan conforme aparecen.").font(.caption) } }
            if !model.discoveryError.isEmpty {
                Nu9veBanner(.warning, message: model.discoveryError, action: Nu9veInlineAction("Reintentar") { model.discover() })
            }
            if compact {
                ImportGrid(model: model, dense: true).frame(minHeight: 92, maxHeight: .infinity).layoutPriority(1)
                if !model.targetIDs.isEmpty {
                    HStack {
                        if !model.gridSelection.isEmpty {
                            Text("Aplicar a \(model.gridSelection.count) seleccionados")
                                .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer()
                        Button("Editar asignación", systemImage: "slider.horizontal.3") { assignmentOpen.toggle() }
                            .buttonStyle(Nu9veButtonStyle()).controlSize(.small)
                            .popover(isPresented: $assignmentOpen) {
                                ScrollView { AssignPanel(model: model, compact: false) }
                                    .frame(maxHeight: 350).frame(width: 320).modifier(CreatorAppearance())
                            }
                    }
                    .onChange(of: model.source) { _, _ in assignmentOpen = false }
                }
            } else {
                HStack(alignment: .top, spacing: 16) {
                    ImportGrid(model: model, dense: false).frame(maxHeight: .infinity)
                    if !model.targetIDs.isEmpty {
                        ScrollView { AssignPanel(model: model, compact: false) }.frame(width: 280).scrollIndicators(.hidden)
                    }
                }.frame(maxHeight: .infinity)
            }
        }.disabled(model.ingestLocked)
    }
}

/// Bulk assignment for the selection, or for everything visible when nothing is selected.
struct AssignPanel: View {
    @Bindable var model: Model
    let compact: Bool
    @State private var title = ""
    @State private var place = ""
    @Environment(\.creatorPalette) private var palette
    private let cameras = ["auto", "dji-drone", "dji-360", "dji-action", "sony", "canon", "nikon", "gopro", "h6", "insta360", "generic"]
    var body: some View {
        // Computed once per render: `targetIDs` builds a set from every visible unit, so calling it per unit
        // made a large card quadratic and froze the window (2026-12-18).
        let ids = model.targetIDs
        let count = ids.count
        VStack(alignment: .leading, spacing: compact ? 8 : 10) {
            HStack {
                Text(model.gridSelection.isEmpty ? "Aplicar a los \(count) visibles" : "Aplicar a \(count) seleccionados").font(.callout.weight(.semibold))
                Spacer()
                if !model.gridSelection.isEmpty { Button("Quitar selección") { model.gridSelection = [] }.buttonStyle(.link).font(.caption) }
                else if !model.visibleUnits.isEmpty { Button("Seleccionar todo") { model.gridSelection = Set(model.visibleUnits.map(\.id)) }.buttonStyle(.link).font(.caption) }
            }
            if !model.units.contains(where: { ids.contains($0.id) && !$0.isSupport }) {
                Text("Los auxiliares se respaldan con el ingreso; no necesitan proyecto propio.").font(.caption).foregroundStyle(.secondary)
            } else if compact {
                projectField
                HStack(spacing: 6) { metadataMenus; Spacer(minLength: 0) }
                HStack(spacing: 6) { Spacer(minLength: 0); copyControls }
                discardControls
            } else {
                projectField
                Button("Usar el proyecto del lote") { model.updateTargets { $0.project = "" } }.buttonStyle(.link).font(.caption)
                discardControls
                HStack(spacing: 8) { metadataMenus }.controlSize(.small)
                Divider()
                copyControls
                rawControls
                Text("Clic selecciona · ⌘ o ⇧ amplían · espacio abre vista rápida").font(.caption2).foregroundStyle(.secondary)
            }
        }
        .modifier(Panel(padding: compact ? 10 : 12))
    }
    private var projectField: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .top, spacing: 6) {
                // A click on a project applies it at once, as the chips always did; typing waits for Aplicar.
                ProjectPicker(model: model, text: $title, placeholder: "Proyecto de la selección",
                              prefer: model.contextProjectNames, chips: compact ? 3 : 5,
                              onPick: { _ in applyTitle() }, onSubmit: applyTitle)
                Button("Aplicar", action: applyTitle).fixedSize().disabled(title.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            ProjectNamePreview(model: model, name: title)
        }
    }
    @ViewBuilder private var metadataMenus: some View {
        Menu {
            Button("Perfil del lote: \(model.profileName(model.profile))") { model.updateTargets { $0.profile = "" } }
            ForEach(model.profiles, id: \.["id"].string) { item in
                Button(item["name"].string) { model.updateTargets { $0.profile = item["id"].string } }
            }
        } label: { Label("Perfil", systemImage: "person.crop.square") }.fixedSize()
        Menu {
            ForEach(cameras, id: \.self) { value in Button(value == "auto" ? String(localized: "Detectada") : value) { model.updateTargets { $0.camera = value } } }
        } label: { Label("Cámara", systemImage: "camera") }.fixedSize()
        TextField("País", text: $place).frame(width: 72).onSubmit { let value = place; model.updateTargets { $0.country = value } }
    }
    /// Left out of the backup and the editing copy; with cleanup, the reviewed plan deletes it from the card.
    @ViewBuilder private var discardControls: some View {
        let ids = model.targetIDs
        let targets = model.units.filter { ids.contains($0.id) && !$0.isSupport && !$0.isOther && $0.category != "stalker" }
        if !targets.isEmpty {
            HStack(spacing: 8) {
                if targets.contains(where: { !$0.discard }) {
                    Button("Descartar", systemImage: "trash") { model.updateTargets { if !$0.isSupport && !$0.isOther && $0.category != "stalker" { $0.discard = true } } }
                }
                if targets.contains(where: \.discard) {
                    Button("Conservar", systemImage: "arrow.uturn.backward") { model.updateTargets { $0.discard = false } }
                }
            }.controlSize(.small)
        }
    }
    @ViewBuilder private var copyControls: some View {
        if model.copyChoice == "some" {
            HStack {
                Button("Copiar al SSD") { model.updateTargets { if $0.canCopyForEditing { $0.copyForEditing = true } } }
                Button("No copiar") { model.updateTargets { $0.copyForEditing = false } }
            }.controlSize(.small)
            if !compact { Text("\(model.units.filter(\.copyForEditing).count) de \(model.units.count) se copiarán al SSD para editar").font(.caption).foregroundStyle(.secondary) }
        } else if compact {
            Button("Elegir qué copiar al SSD") { model.copyChoice = "some" }.buttonStyle(.link).font(.caption)
        } else if model.copyChoice == "all" && !model.isHandycamArchiveOnly {
            Text(model.ingestFilter.map { String(localized: "Al SSD para editar: \(Model.filterLabel($0))") } ?? String(localized: "Todo el lote se copia al SSD para editar.")).font(.caption).foregroundStyle(.secondary)
            Button("Elegir qué copiar al SSD") { model.copyChoice = "some" }.buttonStyle(.link).font(.caption)
        } else {
            Text(model.proposesBackupOnly ? "Sólo respaldo, como propone esta fuente. Pasa el puntero sobre un clip y toca «+ Edición» para copiarlo también al SSD."
                 : "Sólo respaldo: nada se copia al SSD. Toca «+ Edición» en un archivo para copiarlo también.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Button("Elegir qué copiar al SSD") { model.copyChoice = "some" }.buttonStyle(.link).font(.caption)
        }
    }
    /// U1.6: a drone still is a JPG and a DNG; editing gets the JPG unless the person asks for the DNG too.
    @ViewBuilder private var rawControls: some View {
        let ids = model.targetIDs
        let pairs = model.units.filter { ids.contains($0.id) && $0.hasRawPair && !$0.discard }
        if !pairs.isEmpty && !model.noWork {
            let withRaw = pairs.filter(\.workRaw).count
            VStack(alignment: .leading, spacing: 4) {
                Text(withRaw == 0 ? String(localized: "A edición va sólo el JPG. El DNG queda en el archivo y puedes pedirlo después.")
                     : withRaw == pairs.count ? String(localized: "A edición van el JPG y el DNG.")
                     : String(localized: "\(withRaw) de \(pairs.count) fotos van a edición con su DNG; las demás, sólo con el JPG."))
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                HStack {
                    if withRaw < pairs.count { Button("También el DNG") { model.updateTargets { if $0.hasRawPair { $0.workRaw = true } } } }
                    if withRaw > 0 { Button("Sólo el JPG") { model.updateTargets { $0.workRaw = false } } }
                }.controlSize(.small)
            }
        }
    }
    private func applyTitle() {
        let value = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return }
        model.updateTargets { $0.project = value }
    }
}

// MARK: Step 3 · destinations

struct DestinationsStep: View {
    @Environment(\.creatorPalette) private var palette
    @Bindable var model: Model
    let compact: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 5) {
                Nu9veSectionHeader(model.ingestFromSaveAll ? "Poner al día" : "Ingreso individual")
                if !model.source.isEmpty {
                    Label(sourceTitle, systemImage: model.isHandycamArchiveOnly ? "film" : "tray.and.arrow.down")
                        .font(.callout.weight(.semibold)).lineLimit(1).truncationMode(.middle)
                    if model.isHandycamHDD {
                        Text("Convierte los MPG a MP4 y conserva los originales en la cámara.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                if !model.source.isEmpty {
                    TextField(model.projectIsReady && model.project.isEmpty ? "Proyecto común (opcional)" : "Nombre del proyecto",
                              text: $model.project)
                        .textFieldStyle(Nu9veTextFieldStyle())
                        .accessibilityLabel("Nombre del proyecto")
                        .onSubmit { if model.plan == nil { model.nextStep() } }
                    ProjectNamePreview(model: model, name: model.project)
                }
            }
            IngestFlowRow(model: model)
            Nu9veSectionHeader("Respaldo")
            VolumeChoices(model: model, role: "archive", selection: $model.archive, allowNone: false)
            if model.isHandycamArchiveOnly {
                let marked = model.noWork ? 0 : model.units.filter(\.copyForEditing).count
                Label(marked == 0 ? String(localized: "Sólo respaldo · marca un clip con «+ Edición» para copiarlo también al SSD")
                      : String(localized: "Respaldo de todo · \(marked) clips también al SSD para editar"), systemImage: "externaldrive")
                    .font(.caption).foregroundStyle(.secondary)
            } else if let volume = model.sourceWorkVolume {
                Nu9veSectionHeader("Copia para editar")
                Label("Esta carpeta ya está en \(volume["name"].string): es su propia copia para editar, así que sólo se respalda.", systemImage: "info.circle")
                    .font(.callout).foregroundStyle(.secondary)
            } else if model.ingestRules?.copiesForEditing == false {
                Nu9veSectionHeader("Copia para editar")
                Label("Este flujo no hace copia para editar.", systemImage: "info.circle").font(.callout).foregroundStyle(.secondary)
            } else {
                Nu9veSectionHeader("Copia para editar")
                EditingChoice(model: model, compact: compact)
            }
            if model.isHandycamArchiveOnly ? !model.noWork : model.copyChoice != "none" {
                VolumeChoices(model: model, role: "work", selection: $model.work, allowNone: true)
                if model.ingestRules?.waitsForWork == true {
                    Label("Este flujo espera a que el disco de edición esté conectado.", systemImage: "hourglass").font(.caption).foregroundStyle(.secondary)
                } else {
                    Toggle("Si el SSD no está conectado, dejar la copia para editar pendiente", isOn: $model.deferWork)
                }
            }
            if model.ingestRules?.waitsForWork != true && !model.noWork && !model.volumes.contains(where: { $0["id"].string == model.work && $0["online"].bool }) {
                Toggle("Esta vez, continuar sin el SSD y respaldar primero", isOn: $model.archiveExceptionConfirmed).toggleStyle(.checkbox)
            }
            Nu9veSectionHeader("Después de verificar")
            if model.waitsForMissionExport || model.ingestPrimaryImportsMissions {
                ContentMissionBanner(model: model).id("mission-requirement")
            }
            if model.sourceKind == "stalker" {
                Text(model.retainStalkerSource ? "El original Stalker se conserva según Ajustes." : "Después de verificar se revisa Clipper y se libera el original Stalker; si algo falla, se conserva.")
                    .font(.caption).foregroundStyle(.secondary)
            } else if model.isHandycamArchiveOnly {
                Text(model.isHandycamHDD ? "Para borrar grabaciones, usa el menú de la Handycam." : "Los MP4 de la carpeta de origen se conservan.")
                    .font(.caption).foregroundStyle(.secondary)
            } else if model.ingestRules?.cleansCard == false {
                Label("Este flujo conserva la tarjeta como está.", systemImage: "lock").font(.callout).foregroundStyle(.secondary)
            } else {
                Toggle("Limpiar la SD después de verificar todos los destinos", isOn: $model.cleanup).disabled(model.selectedCard == nil)
                if model.selectedCard?["hint"]["recommendation"].string == "sony_format_in_camera" {
                    Text("Sony: se borran los clips verificados; los índices se conservan hasta formatear en la cámara.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            ForEach(model.spaceWarnings, id: \.self) { Label($0, systemImage: "exclamationmark.triangle").foregroundStyle(palette.warning) }
            Button("Registrar otro disco…") { model.openSettings?("disks") }.buttonStyle(.link)
        }
        .disabled(model.ingestLocked)
        .onAppear { model.loadRecipe() }
    }

    private var sourceTitle: String {
        let name = URL(fileURLWithPath: model.source).lastPathComponent
        if model.isHandycamHistory { return String(localized: "Histórico Handycam · \(name)") }
        if model.sourceKind == "stalker" { return "Stalker · " + name }
        if let card = model.selectedCard, card["hint"] != .null {
            let label = model.cardKindLabel(card["hint"])
            if !model.isHandycamHDD || model.handycamModel(card["hint"]) != nil { return label + " · " + name }
        }
        return model.isHandycamHDD ? "Sony Handycam · " + name : name
    }
}

struct VolumeChoices: View {
    @Bindable var model: Model
    let role: String
    @Binding var selection: String
    let allowNone: Bool
    @Environment(\.creatorPalette) private var palette
    var body: some View {
        let options = model.volumes.filter { $0["role"].string == role }
        VStack(alignment: .leading, spacing: 6) {
            if allowNone { row(id: "", title: String(localized: "Sin SSD"), detail: String(localized: "Sólo respaldo ahora"), online: true) }
            ForEach(options, id: \.["id"].string) { value in
                row(id: value["id"].string, title: value["name"].string,
                    detail: value["online"].bool ? (value["free"] == .null ? String(localized: "Conectado") : String(localized: "\(bytesLabel(value["free"].double)) libres")) : String(localized: "Desconectado"),
                    online: value["online"].bool)
            }
            if options.isEmpty { Text("No hay discos registrados para este rol.").font(.caption).foregroundStyle(.secondary) }
        }
    }
    private func row(id: String, title: String, detail: String, online: Bool) -> some View {
        Button { selection = id } label: {
            HStack {
                Image(systemName: selection == id ? "largecircle.fill.circle" : "circle").foregroundStyle(selection == id ? palette.accentText : palette.muted)
                Text(title).fontWeight(selection == id ? .semibold : .regular)
                Text(detail).font(.caption).foregroundStyle(online ? Color.secondary : palette.warning)
                Spacer()
            }.padding(.vertical, 5).padding(.horizontal, 8).contentShape(Rectangle())
            .background(selection == id ? palette.raised.opacity(0.5) : .clear, in: palette.control)
        }.buttonStyle(.plain)
    }
}

// MARK: Step 4 · review

struct ReviewStep: View {
    @Bindable var model: Model
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if model.plan != nil {
                PlanReview(model: model)
            } else if model.busy {
                HStack { ProgressView().controlSize(.small); Text(model.message) }
            } else {
                Nu9veSectionHeader("Antes de revisar")
                if model.planBlockers.isEmpty {
                    Text("«Preparar plan» calcula rutas y espacio para que los revises.").foregroundStyle(.secondary)
                } else {
                    ForEach(model.planBlockers, id: \.self) { Label($0, systemImage: "circle.dashed") }
                    HStack {
                        if model.source.isEmpty { Button("Elegir fuente") { model.goToStep(.source) } }
                        if model.units.contains(where: \.needsCameraReview) { Button("Clasificar en Contenido") { model.typeFilter = "dji"; model.goToStep(.content) } }
                    }
                }
            }
        }
    }
}

struct PlanReview: View {
    @Bindable var model: Model
    @Environment(\.creatorPalette) private var palette
    var body: some View {
        if let plan = model.plan {
            let files = plan["files"].array
            let bytes = files.reduce(0.0) { $0 + $1["stamp"]["size"].double }
            VStack(alignment: .leading, spacing: 10) {
                Label("Plan revisable · \(files.count) archivos · \(bytesLabel(bytes))", systemImage: "checklist").font(palette.heading(.title3))
                let projects = Dictionary(grouping: plan["units"].array.filter { !$0["support"].bool }) { $0["project"].string }
                FlowSummary(items: projects.keys.sorted().map { title in
                    let count = projects[title, default: []].count
                    return count > 1 ? "\(title) (\(count))" : title
                })
                VStack(alignment: .leading, spacing: 4) {
                    Label("Respaldo en \(model.volume(plan["archive_id"].string)?["name"].string ?? plan["archive_id"].string)", systemImage: "externaldrive.fill")
                    Label(plan["work_id"] == .null ? model.workLabel(plan["work_delivery_status"].string) : String(localized: "Copias para editar en \(model.volume(plan["work_id"].string)?["name"].string ?? "") verificadas antes de limpiar"), systemImage: "externaldrive")
                    Label(cleanupText(plan), systemImage: plan["cleanup"].bool || plan["release_stalker_source"].bool ? "exclamationmark.triangle" : "lock")
                        .foregroundStyle(plan["cleanup"].bool || plan["release_stalker_source"].bool ? palette.warning : palette.ink)
                }.font(.callout)
                PlanMissions(model: model, plan: plan)
                if plan["source_kind"].string == "delivery" {
                    Toggle("Conservar en el disco de edición", isOn: Binding(get: { model.finalsKeepSource }, set: { value in
                        model.finalsKeepSource = value
                        if let group = model.finalsGroup { model.planFinals(group) }
                    }))
                    .toggleStyle(.checkbox).font(.callout).disabled(model.busy)
                    let skipped = plan["already_archived"].array.count
                    if skipped > 0 { Label("Ya en el respaldo con igual nombre y tamaño; se quedan en la carpeta: \(skipped)", systemImage: "equal.circle").font(.callout) }
                }
                if !plan["discarded"].array.isEmpty {
                    let bytes = plan["discarded"].array.reduce(0.0) { $0 + $1["bytes"].double }
                    Label(plan["cleanup"].bool
                          ? String(localized: "\(plan["discarded"].array.count) descartadas (\(bytesLabel(bytes))): no se respaldan y se borran de la SD al limpiar, sin copia.")
                          : String(localized: "\(plan["discarded"].array.count) descartadas (\(bytesLabel(bytes))): no se respaldan y se quedan en el origen."), systemImage: "xmark.bin")
                        .font(.callout).foregroundStyle(palette.warning)
                }
                if plan["source_kind"].string != "delivery" && !plan["already_archived"].array.isEmpty {
                    let count = plan["already_archived"].array.count
                    let summary = plan["handycam"].string == "history"
                        ? String(localized: "\(count) duplicados exactos por SHA-256. Quedan en su carpeta de origen.")
                        : String(localized: "\(count) archivos ya están en el respaldo por un ingreso anterior (mismo nombre y tamaño): no se copian otra vez y se quedan en el origen.")
                    Label(summary, systemImage: "equal.circle").font(.callout).foregroundStyle(.secondary)
                }
                PlanTable(model: model, plan: plan)
            }
            .modifier(Panel(padding: 14))
        }
    }
    func cleanupText(_ plan: JSONValue) -> String {
        if plan["origin"]["kind"].string == "remote_capture" { return String(localized: "Se copia y se verifica en tus discos. Por ahora la otra Mac conserva su original.") }
        if plan["source_kind"].string == "stalker" {
            return plan["release_stalker_source"].bool
                ? String(localized: "Después de verificar se revisa Clipper y se libera el original Stalker; si algo falla, se conserva.")
                : String(localized: "El original Stalker se conserva según Ajustes.")
        }
        if !plan["cleanup"].bool { return String(localized: "El origen se conserva.") }
        if plan["source_kind"].string == "delivery" { return String(localized: "Después de verificar y volver a leer cada archivo, se borra del disco de edición. Las carpetas se quedan.") }
        return plan["cleanup_profile"].string == "sony_clips_then_format"
            ? String(localized: "Después de verificar se borran los clips; termina con formato en la cámara.")
            : String(localized: "La SD se limpia después de verificar.")
    }
}

struct FlowSummary: View {
    let items: [String]
    @Environment(\.creatorPalette) private var palette
    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 6) {
                ForEach(items, id: \.self) { Text($0).font(.caption.weight(.medium)).padding(.horizontal, 8).padding(.vertical, 3).background(palette.raised.opacity(0.6), in: palette.pill) }
            }
        }.scrollIndicators(.hidden)
    }
}

// MARK: Step 5 · copy and result

struct RunStep: View {
    @Environment(\.creatorPalette) private var palette
    @Bindable var model: Model
    private var runNote: LocalizedStringKey {
        guard let plan = model.plan else { return "Cancelar se detiene en un punto recuperable." }
        if plan["cleanup"].bool {
            return "Cada archivo se copia y se verifica en cada destino; el origen se relee antes de retirarlo. Cancelar se detiene en un punto recuperable y lo verificado se conserva."
        }
        return "Cada archivo se copia y se verifica en cada destino; el origen se conserva. Cancelar se detiene en un punto recuperable y lo verificado se conserva."
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if model.busy && model.lastResult == nil {
                // The core's view of the record; its time left replaces the job's `eta_seconds`.
                ActionProgressScreen(model.actionSnapshot(.ingest),
                                     title: model.plan?["source_kind"].string == "delivery" ? "Respaldando publicados" : "Copiando y verificando",
                                     note: runNote)
                    .frame(minHeight: 380)
            } else if let result = model.lastResult {
                Label(model.jobLabel(result), systemImage: "checkmark.seal.fill").font(palette.heading(.title3)).foregroundStyle(palette.success)
                if result["state"].string == "camera_action_required", model.cleanupProfile(result) == "sony_clips_then_format" {
                    Text("Formatea la tarjeta en la cámara. Nüün la comprobará cuando la vuelvas a conectar.").foregroundStyle(.secondary)
                }
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) {
                        resultMediaActions
                        resultNavigation
                    }.fixedSize(horizontal: true, vertical: false)
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 8) { resultMediaActions }
                        HStack(spacing: 8) { resultNavigation }
                    }
                }
                .disabled(model.busy)
            } else {
                Text("La operación se detuvo. Revisa el mensaje y el estado en Actividad.").foregroundStyle(.secondary)
                HStack {
                    // U3: the job that stopped picks up where it left off; what was verified is kept.
                    if let job = model.jobs.first(where: { $0["id"].string == model.activeJobID }), model.resumable(job) {
                        Button("Reanudar") { model.resume(job["id"].string) }.buttonStyle(Nu9veButtonStyle(prominent: true))
                    }
                    Button("Volver a revisar") { model.goToStep(.review) }
                    Button("Abrir actividad") { model.open(.activity); model.changeMode?(.full) }
                }
            }
        }
    }

    @ViewBuilder private var resultMediaActions: some View {
        if model.selectedCard != nil {
            Button("Expulsar SD", systemImage: "eject") { model.ingestResultAction(.eject) }
        }
        Button("Abrir biblioteca") { model.ingestResultAction(.library) }
        Button("Abrir actividad") { model.ingestResultAction(.activity) }
    }

    @ViewBuilder private var resultNavigation: some View {
        Button("Ir a Inicio", systemImage: "house") { model.ingestResultAction(.home) }
        Button("Nueva ingesta", systemImage: "plus") { model.ingestResultAction(.newIngest) }
    }
}


/// Ask the same engine that names projects; no second slug implementation in Swift.
struct ProjectNamePreview: View {
    let model: Model
    let name: String
    @State private var resolved = ""
    @State private var resolvedInput = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !resolved.isEmpty && resolvedInput == name {
                Text("Se guardará como: \(resolved)").font(.caption).foregroundStyle(.secondary)
                    .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            }
        }
        .task(id: name) {
            resolved = ""
            guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
            try? await Task.sleep(for: .milliseconds(200))
            guard !Task.isCancelled, let reader = model.reader else { return }
            if let value = try? await reader.call("project_preview", ["name": .string(name)]), !Task.isCancelled {
                resolvedInput = name; resolved = value["name"].string
            }
        }
    }
}
