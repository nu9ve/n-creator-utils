import NuMacShell
import AppKit
import SwiftUI
import NuunCore

/// How each block behaves today. A label here is a claim about the engine, so «missing» stays until it exists.
enum FlowStep {
    case automatic, confirmed, manual, missing
    var title: LocalizedStringKey {
        switch self {
        case .automatic: "Automático"
        case .confirmed: "Lo confirmas en el plan"
        case .manual: "Lo haces tú"
        case .missing: "Aún no disponible"
        }
    }
    var symbol: String {
        switch self {
        case .automatic: "bolt.fill"
        case .confirmed: "checkmark.shield"
        case .manual: "hand.point.up.left"
        case .missing: "clock.badge.questionmark"
        }
    }
}

enum FlowMaturity {
    case inUse, toValidate, detectsOnly, planned
    var title: LocalizedStringKey {
        switch self {
        case .inUse: "En uso"
        case .toValidate: "Falta probar con equipo real"
        case .detectsOnly: "Sólo detecta"
        case .planned: "Por construir"
        }
    }
    var color: Color {
        switch self {
        case .inUse: .green
        case .toValidate: .orange
        case .detectsOnly: .blue
        case .planned: .secondary
        }
    }
}

struct FlowBlock: Identifiable {
    let id = UUID()
    let symbol: String
    let title: String
    var detail = ""
    let step: FlowStep
    /// What the recipe recognizes for this block (card labels, devices, mission flows).
    var recognizes: [String] = []
}

/// What this Mac knows now about a recipe block: a disk's name, a count, a setting.
struct FlowBlockLive {
    var title: String?
    var detail: String?
    var step: FlowStep?
}

extension FlowStep {
    /// The recipe's `step` (`nuun_recipe::STEPS`); anything else reads as not available.
    init(recipe: String) {
        switch recipe {
        case "automatic": self = .automatic
        case "confirmed": self = .confirmed
        case "manual": self = .manual
        default: self = .missing
        }
    }
}

/// A registered disk a flow uses, and what for. An empty id is a role nobody chose yet.
struct FlowDisk: Hashable {
    let id: String
    let use: String
}

struct ProductFlow: Identifiable {
    let id: String
    let symbol: String
    let title: LocalizedStringKey
    let summary: LocalizedStringKey
    let maturity: FlowMaturity
    let stages: [[FlowBlock]]
    var disks: [FlowDisk] = []
    /// What is still to build or to accept with real equipment (2026-12-01, asked by the user): it stays listed until
    /// it is done, so flows are not made editable or configurable before they work.
    var gaps: [String] = []
}

extension Model {
    private func volumeName(_ id: String, role: String, fallback: String) -> String {
        (volumes.first { $0["id"].string == id } ?? (role.isEmpty ? nil : volumes.first { $0["role"].string == role }))?["name"].string ?? fallback
    }
    /// The flow a «Poner al día» row belongs to: the same rows, grouped by flow.
    func flowID(_ item: SaveAllItem) -> String {
        switch item.action {
        case .card, .work, .job: "camera"
        case .stalker, .localRelease: "stalker"
        case .finals, .closure: "finals"
        case .missions: "drone"
        case .music: "music"
        case .suite(let suggestion): suggestion["flow"].string.hasPrefix("work_copy") ? "workcopy" : "conversations"
        // A folder backup is the living backup (mix); another saved plan, the camera's batch.
        case .plan(let key): key.hasPrefix("living:") ? "music" : "camera"
        }
    }

    /// What nüün does today, with this person's disks. Nothing here starts anything: plans stay the only way to act.
    /// Each flow's blocks come from the recipe (`recipe` → `flows`, generated and validated by `nuun_recipe::flows`);
    /// this only adds what is live here: disk names, counts and settings. Maturity, disks and gaps are this app's
    /// state of each flow, not recipe data.
    var productFlows: [ProductFlow] {
        let backup = volumeName(archive, role: "archive", fallback: String(localized: "Respaldo"))
        let editing = volumeName(work, role: "work", fallback: String(localized: "Disco de edición"))
        let cards = sourceCards.count
        let groups = finals?["groups"].array ?? []
        let due = Int(groups.reduce(0) { $0 + $1["pending"].double })
        let waiting = Int(groups.reduce(0) { $0 + $1["waiting"].double })
        let mediaDisks = [FlowDisk(id: archive, use: String(localized: "Respaldo")), FlowDisk(id: work, use: String(localized: "Edición"))]
        let musicSSD = volumeName(musicWork, role: "", fallback: String(localized: "SSD de música"))
        let musicBackup = volumeName(musicArchive, role: "", fallback: String(localized: "Respaldo de música"))
        let owed = musicOnlyOnWork
        let conversationArchive = conversations?["archive"]["id"].string ?? ""
        let conversationWorking = conversations?["working"]["volume_id"].string ?? ""
        let workCopies = visibleSuiteSuggestions.filter { $0["flow"].string.hasPrefix("work_copy") }
        let copyDisks = Array(Set(workCopies.flatMap { [FlowDisk(id: $0["source"]["volume_id"].string, use: String(localized: "Origen de la copia")),
                                                       FlowDisk(id: $0["destination"]["volume_id"].string, use: String(localized: "Destino de la copia"))] }))
            .filter { !$0.id.isEmpty }.sorted { $0.use < $1.use }
        let diskNames = [
            "archive": backup, "work": editing,
            "music_work": "\(musicSSD)/\(musicWorkFolder)", "music_archive": "\(musicBackup)/\(musicArchiveFolder)",
            "conversations_archive": volumeName(conversationArchive, role: "", fallback: String(localized: "Respaldo")),
            "conversations_working": volumeName(conversationWorking, role: "", fallback: String(localized: "Copia de trabajo")),
        ]
        let connected = cards > 0 ? String(localized: "Conectadas: \(cards)") : String(localized: "Ninguna conectada")
        let live: [String: FlowBlockLive] = [
            "camera.card": FlowBlockLive(detail: connected),
            "photos.card": FlowBlockLive(detail: connected),
            "drone.card": FlowBlockLive(detail: connected),
            "stalker.stalker": FlowBlockLive(detail: String(localized: "\(pendingCaptures.count) pendientes")),
            "stalker.release_source": retainStalkerSource
                ? FlowBlockLive(detail: String(localized: "Desactivado en Ajustes → Capturas"), step: .manual) : FlowBlockLive(),
            "finals.finals": FlowBlockLive(title: String(localized: "Finales en \(editing)"), detail: String(localized: "Esperan publicarse: \(waiting)")),
            "finals.publish": FlowBlockLive(detail: String(localized: "Por respaldar: \(due)")),
            "finals.release_work": FlowBlockLive(title: String(localized: "Liberar de \(editing)")),
            "music.batch": FlowBlockLive(detail: String(localized: "Por detectar: \(downloadBatches.count)")),
            "music.music_archive": owed.tracks > 0 ? FlowBlockLive(detail: String(localized: "Sólo en el SSD: \(owed.tracks) pistas")) : FlowBlockLive(),
        ]
        let recipeFlows = recipeSummary?["flows"].array ?? []
        func stages(_ flow: String) -> [[FlowBlock]] {
            guard let declared = recipeFlows.first(where: { $0["id"].string == flow }) else { return [] }
            return declared["stages"].array.map { stage in
                stage.array.map { block in
                    let change = live["\(flow).\(block["id"].string)"] ?? FlowBlockLive()
                    return FlowBlock(symbol: block["symbol"].string,
                                     title: change.title ?? diskNames[block["disk"].string] ?? Self.recipeText(block["title"].string),
                                     detail: change.detail ?? Self.recipeText(block["detail"].string),
                                     step: change.step ?? FlowStep(recipe: block["step"].string),
                                     recognizes: block["recognizes"].array.map(\.string))
                }
            }
        }
        let known = [
            ProductFlow(id: "camera", symbol: "video", title: "Video de cámara", summary: "Del SD al respaldo y al disco de edición. La tarjeta queda libre sólo cuando las copias requeridas están verificadas.", maturity: .inUse, stages: stages("camera"),
                disks: mediaDisks,
                gaps: [String(localized: "Guardar con una SD real en el día a día (puerta física de release)"),
                       String(localized: "Cobertura del EDICION contra el respaldo")]),
            ProductFlow(id: "stalker", symbol: "record.circle", title: "Capturas Stalker", summary: "Sesiones terminadas, siempre como bundle completo. El original local se libera sólo si Clipper confirma que puede seguir sin él.", maturity: .inUse, stages: stages("stalker"),
                disks: mediaDisks,
                gaps: [String(localized: "Silenciar los sonidos de la Mac mientras Stalker graba (decisión pendiente)")]),
            ProductFlow(id: "finals", symbol: "checkmark.seal", title: "Finales", summary: "Respalda las entregas del proyecto y conserva en edición las que todavía vas a publicar.", maturity: .toValidate, stages: stages("finals"),
                disks: [FlowDisk(id: work, use: String(localized: "Finales")), FlowDisk(id: archive, use: String(localized: "Respaldo"))],
                gaps: [String(localized: "Aceptación física del respaldo y la liberación de publicados")]),
            ProductFlow(id: "music", symbol: "music.note.list", title: "Música", summary: "Un enlace se descarga a una carpeta de Descargas; la tanda se copia al SSD de música y se verifica, y sólo entonces Descargas va a la Papelera. La carpeta de trabajo del SSD se respalda entera, en un solo sentido: sólo lo nuevo o cambiado, sin borrar nada del respaldo.", maturity: .toValidate, stages: stages("music"),
                disks: [FlowDisk(id: musicWork, use: String(localized: "Trabajo de música")), FlowDisk(id: musicArchive, use: String(localized: "Respaldo de música"))],
                gaps: [String(localized: "Aplicar una tanda real con el SSD de música y comprobar la Papelera"),
                       String(localized: "Primer respaldo real de la carpeta de trabajo y una segunda pasada sin cambios"),
                       String(localized: "Respaldo automático al conectar: hoy se revisa y se aplica desde «Poner al día»"),
                       String(localized: "Probar una URL por descargador y abrir enlaces con dos perfiles de Brave")]),
            ProductFlow(id: "conversations", symbol: "bubble.left.and.text.bubble.right", title: "Conversaciones", summary: "Las conversaciones de agentes se respaldan en el disco activo, sólo lo nuevo, y opcionalmente se mantiene una copia de trabajo en un SSD portable.", maturity: .toValidate, stages: stages("conversations"),
                disks: [FlowDisk(id: conversationArchive, use: String(localized: "Respaldo de conversaciones")), FlowDisk(id: conversationWorking, use: String(localized: "Copia de conversaciones"))],
                gaps: [String(localized: "Aceptar la tarjeta de conversaciones en ventana en la M4")]),
            ProductFlow(id: "workcopy", symbol: "arrow.triangle.2.circlepath", title: "Copias entre discos", summary: "Trabajo de un disco de edición a otro: el plan compara con los recibos y copia sólo lo nuevo o cambiado.", maturity: .toValidate, stages: stages("workcopy"),
                disks: copyDisks,
                gaps: [String(localized: "Medir un plan incremental con miles de archivos y pocos nuevos")]),
            ProductFlow(id: "photos", symbol: "photo", title: "Fotos", summary: "RAW y JPG viajan juntos al respaldo general por tipo y fecha. Primero se respalda y después se criba en Kyū.", maturity: .toValidate, stages: stages("photos"),
                disks: mediaDisks,
                gaps: [String(localized: "Sólo vista previa: falta una tarjeta de fotos real")]),
            ProductFlow(id: "audio", symbol: "waveform", title: "Audio grabado", summary: "Una grabadora como la H6 pide su disco de audio; sin él hay que confirmar la excepción para esa operación.", maturity: .toValidate, stages: stages("audio"),
                disks: [FlowDisk(id: archive, use: String(localized: "Respaldo"))],
                gaps: [String(localized: "Sólo fixtures: falta una tarjeta H6 real y SONIDO")]),
            ProductFlow(id: "drone", symbol: "airplane", title: "Dron y misiones", summary: "El dispositivo se reconoce por su EXIF, nunca por la marca o la carpeta. Las fotos de una misión van a su sesión y su JPG a Atlas; la tarjeta se libera sólo si el registro de misiones cubre todas sus fotos.", maturity: .inUse, stages: stages("drone"),
                disks: mediaDisks,
                gaps: [String(localized: "Atlas aún no lee el handoff")]),
            ProductFlow(id: "living", symbol: "folder.badge.gearshape", title: "Carpetas vivas", summary: "Producción y samples que cambian: copiar sólo lo nuevo, sin renombrar, sin limpiar el origen y sin propagar borrados. El motor ya lo hace; mix y conversaciones lo usan.", maturity: .toValidate, stages: stages("living"),
                disks: [FlowDisk(id: archive, use: String(localized: "Respaldo de carpetas vivas"))],
                gaps: [String(localized: "Elegir y registrar una carpeta desde la app (hoy sólo por CLI)"),
                       String(localized: "Ver el informe de referencias de Ableton antes de copiar"),
                       String(localized: "Abrir en Ableton el set respaldado del piloto")]),
        ]
        // A flow the recipe adds is data too: it shows with its blocks, as not built yet here.
        let ids = Set(known.map(\.id))
        let added = recipeFlows.filter { !ids.contains($0["id"].string) && !$0["id"].string.isEmpty }.map { flow in
            ProductFlow(id: flow["id"].string, symbol: flow["symbol"].string.isEmpty ? "square.stack.3d.up" : flow["symbol"].string,
                        title: LocalizedStringKey(flow["title"].string), summary: LocalizedStringKey(flow["summary"].string),
                        maturity: .planned, stages: stages(flow["id"].string))
        }
        return known + added
    }

    /// Recipe text in this app's language: the template's Spanish is the key, as `String(localized:)` would use.
    static func recipeText(_ text: String) -> String {
        text.isEmpty ? "" : Bundle.main.localizedString(forKey: text, value: text, table: nil)
    }

    /// Every registered disk and the flows that use it, plus roles a flow needs that nobody chose.
    var diskUses: [(disk: JSONValue?, uses: [(flow: ProductFlow, use: String)])] {
        let flows = productFlows
        var result: [(disk: JSONValue?, uses: [(flow: ProductFlow, use: String)])] = volumes.map { disk in
            (disk, flows.flatMap { flow in flow.disks.filter { $0.id == disk["id"].string }.map { (flow, $0.use) } })
        }
        let known = Set(volumes.map(\.["id"].string))
        let unchosen = flows.flatMap { flow in flow.disks.filter { !known.contains($0.id) }.map { (flow: flow, use: $0.use) } }
        if !unchosen.isEmpty { result.append((nil, unchosen)) }
        return result
    }
}

/// Whether nüün shows what is still to build or to accept with real equipment (U9, 2026-12-17, asked by the user):
/// one switch in Ajustes → Diagnóstico, in every build, release included, so a release shows whether anything is left.
/// Removing it is removing this, the «En desarrollo» section and the switch; the flows do not change.
enum DevelopmentStatus {
    static let key = "nuun.showDevelopment"
}

struct FlowsView: View {
    @Bindable var model: Model
    @Environment(\.creatorPalette) private var palette
    @AppStorage(DevelopmentStatus.key) private var showDevelopment = true
    private var flows: [ProductFlow] { model.productFlows }
    /// What a person sees: the flows that work, and Stalker only with a Stalker library on this Mac.
    private var userFlows: [ProductFlow] {
        flows.filter { $0.maturity != .planned && ($0.id != "stalker" || !model.captureRoots.isEmpty || !model.pendingCaptures.isEmpty) }
    }
    private var selected: ProductFlow { flows.first { $0.id == model.flowSelection } ?? userFlows.first ?? flows[0] }
    private var showsDisks: Bool { model.flowSelection == "disks" }
    private var showsDevelopment: Bool { showDevelopment && model.flowSelection == "development" }
    var body: some View {
        let items = model.saveAllItems
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 2) {
                        entry(id: "disks", symbol: "externaldrive.connected.to.line.below", title: "Discos y flujos", trailing: AnyView(EmptyView()))
                        Divider().padding(.vertical, 4)
                        ForEach(userFlows) { flow in
                            let count = items.filter { model.flowID($0) == flow.id }.count
                            entry(id: flow.id, symbol: flow.symbol, title: flow.title, trailing: AnyView(Group {
                                if count > 0 { Text("\(count)").font(.caption2.monospacedDigit().weight(.semibold)).foregroundStyle(palette.accentText) }
                            }))
                        }
                    }.padding(10)
                }
                if showDevelopment {
                    Divider()
                    VStack(alignment: .leading, spacing: 2) {
                        Text("En desarrollo").font(.caption.weight(.semibold)).foregroundStyle(.secondary).padding(.horizontal, 10)
                        entry(id: "development", symbol: "hammer", title: "Lo que falta", trailing: AnyView(
                            Text("\(flows.reduce(0) { $0 + $1.gaps.count })").font(.caption2.monospacedDigit()).foregroundStyle(.secondary)))
                    }.padding(10)
                }
            }
            // As wide as its longest name: a monospaced skin or another language needs more than 210.
            .frame(minWidth: 210).fixedSize(horizontal: true, vertical: false)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if showsDevelopment {
                        PageHeader(title: "Lo que falta", subtitle: "Lo que falta construir o probar con equipo real, por flujo. Se apaga en Ajustes → Diagnóstico.") { EmptyView() }
                        DevelopmentGaps(model: model, flows: flows)
                    } else if showsDisks {
                        PageHeader(title: "Discos y flujos", subtitle: "Qué flujo usa cada disco y para qué. Se elige en Ajustes, en Destinos de música y en Conversaciones.") { EmptyView() }
                        DiskFlowMap(model: model)
                    } else {
                        PageHeader(title: selected.title, subtitle: selected.summary) { EmptyView() }
                        FlowNow(model: model, items: items.filter { model.flowID($0) == selected.id })
                        if selected.id == "finals" {
                            ViewThatFits(in: .horizontal) {
                                HStack(alignment: .top, spacing: 12) {
                                    FlowPipeline(flow: selected).frame(minWidth: 430)
                                    FinalsRetirementSettings(clipperAvailable: model.clipperAvailable).frame(width: 244)
                                }
                                VStack(alignment: .leading, spacing: 10) {
                                    FlowPipeline(flow: selected)
                                    FinalsRetirementSettings(clipperAvailable: model.clipperAvailable)
                                }
                            }
                        } else {
                            FlowPipeline(flow: selected)
                        }
                        if let reason = model.recipeSummary?["flows_error"].string, !reason.isEmpty {
                            Label(String(localized: "La receta guardada no se puede dibujar: \(reason)"), systemImage: "exclamationmark.triangle")
                                .font(.caption).foregroundStyle(palette.warning)
                        }
                        FlowLegend()
                        FlowDisksAndNext(model: model, flow: selected)
                        if selected.id == "finals" { FinalsFolders(model: model) }
                        if selected.id == "drone" { ArchivedMissionReview(model: model) }
                        if selected.id == "camera" || selected.id == "drone" || selected.id == "photos",
                           let recipe = model.recipeSummary { RecipeRecognition(recipe: recipe) }
                    }
                    Text("Muestra lo que hace nüün hoy, con tus discos. Todavía no se edita aquí; nada se mueve sin un plan revisado.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 20).padding(.vertical, 14)
            }
        }
        // Names and sizes only, and at most every 15 minutes; the same check Inicio makes.
        .onAppear { model.checkFinals(); model.loadRecipe() }
    }

    private func entry(id: String, symbol: String, title: LocalizedStringKey, trailing: AnyView) -> some View {
        let isSelected = id == (showsDisks ? "disks" : selected.id)
        return Button { model.flowSelection = id } label: {
            HStack(spacing: 8) {
                Image(systemName: symbol).frame(width: 18)
                Text(title).lineLimit(1)
                Spacer(minLength: 4)
                trailing
            }
            .font(.callout.weight(isSelected ? .semibold : .regular))
            .padding(.horizontal, 10).padding(.vertical, 7)
            .background(isSelected ? palette.accentSoft : .clear, in: palette.control)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// What this flow has pending right now: the same rows «Poner al día» lists, with the same action.
struct FlowNow: View {
    @Environment(\.creatorPalette) private var palette
    @Bindable var model: Model
    let items: [SaveAllItem]
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Nu9veSectionHeader("Ahora")
            if items.isEmpty {
                Text("Nada pendiente en este flujo.").font(.callout).foregroundStyle(.secondary)
            }
            ForEach(items) { item in
                HStack(spacing: 8) {
                    Image(systemName: item.action.symbol).foregroundStyle(.secondary).frame(width: 18)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(item.title).lineLimit(1)
                        Text(item.blocked ?? item.detail).font(.caption).foregroundStyle(item.blocked == nil ? Color.secondary : palette.warning).lineLimit(1)
                    }
                    Spacer(minLength: 6)
                    Button(item.blocked == nil ? item.action.label : "Resolver") {
                        if item.blocked == nil { model.openSaveAllItem(item) } else { model.openSaveAllFix(item) }
                    }
                    .controlSize(.small).disabled(model.busy)
                }
            }
        }
        .modifier(Panel())
    }
}

/// The disks this flow uses (connected or not) and what the person can do next for it to work (U9): choose a disk
/// nobody chose, connect one that is away. What is still to build or to test is not here: it is in «En desarrollo».
struct FlowDisksAndNext: View {
    @Bindable var model: Model
    let flow: ProductFlow
    var body: some View {
        let steps = model.flowNextSteps(flow)
        HStack(alignment: .top, spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                Nu9veSectionHeader("Discos")
                if flow.disks.isEmpty {
                    Text("Ningún disco por ahora.").font(.caption).foregroundStyle(.secondary)
                }
                ForEach(flow.disks, id: \.self) { disk in
                    DiskLine(disk: model.volumes.first { $0["id"].string == disk.id }, use: disk.use)
                }
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .modifier(Panel())
            VStack(alignment: .leading, spacing: 6) {
                Nu9veSectionHeader("Qué sigue")
                if steps.isEmpty {
                    Text("Listo: tiene todo lo que necesita.").font(.caption).foregroundStyle(.secondary)
                }
                ForEach(steps) { step in
                    HStack(spacing: 8) {
                        Text(verbatim: step.text).font(.callout).fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 4)
                        if let action = step.action {
                            Button(step.label, action: action).controlSize(.small)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .modifier(Panel())
        }
    }
}

struct FlowNextStep: Identifiable {
    let id: String
    let text: String
    var label: LocalizedStringKey = "Elegir…"
    var action: (() -> Void)?
}

extension Model {
    /// What the person does for a flow to work: one step per disk nobody chose (with where it is chosen) and per
    /// chosen disk that is not connected.
    func flowNextSteps(_ flow: ProductFlow) -> [FlowNextStep] {
        flow.disks.enumerated().compactMap { index, disk in
            guard let volume = volumes.first(where: { $0["id"].string == disk.id }) else {
                return FlowNextStep(id: "choose:\(index)", text: String(localized: "Elige el disco de \(disk.use)")) { [self] in
                    switch flow.id {
                    case "music": route = .home; showMusicDestinations = true
                    case "conversations": openSettings?("conversations")
                    default: openSettings?("disks")
                    }
                }
            }
            guard !volume["online"].bool else { return nil }
            return FlowNextStep(id: "connect:\(index)", text: String(localized: "Conecta \(volume["name"].string) (\(disk.use))"))
        }
    }
}

/// «En desarrollo» → «Lo que falta»: each flow with how far it is and what is still to build or to accept with real
/// equipment. Only with the switch on.
struct DevelopmentGaps: View {
    @Environment(\.creatorPalette) private var palette
    @Bindable var model: Model
    let flows: [ProductFlow]
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(flows) { flow in
                VStack(alignment: .leading, spacing: 6) {
                    Button { model.flowSelection = flow.id } label: {
                        HStack(spacing: 8) {
                            Image(systemName: flow.symbol).frame(width: 18).foregroundStyle(.secondary)
                            Text(flow.title).font(.headline)
                            Spacer(minLength: 4)
                            Label { Text(flow.maturity.title) } icon: { Circle().fill(flow.maturity.color).frame(width: 7, height: 7) }
                                .font(.caption).foregroundStyle(.secondary)
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain)
                    if flow.gaps.isEmpty {
                        Text("Nada pendiente de construir o probar.").font(.caption).foregroundStyle(.secondary)
                    }
                    ForEach(flow.gaps, id: \.self) { gap in
                        Label { Text(verbatim: gap).font(.callout).fixedSize(horizontal: false, vertical: true) } icon: {
                            Image(systemName: "clock.badge.questionmark").foregroundStyle(palette.warning)
                        }
                    }
                }
                .modifier(Panel())
            }
        }
    }
}

struct DiskLine: View {
    @Environment(\.creatorPalette) private var palette
    let disk: JSONValue?
    let use: String
    var body: some View {
        HStack(spacing: 8) {
            Circle().fill(disk?["online"].bool == true ? Color.green : Color.secondary.opacity(0.5)).frame(width: 7, height: 7)
            Text(disk?["name"].string ?? String(localized: "Sin elegir")).fontWeight(.medium).lineLimit(1)
                .foregroundStyle(disk == nil ? palette.warning : Color.primary)
            Text(verbatim: use).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            Spacer(minLength: 0)
            if let disk { Text(disk["online"].bool ? "Conectado" : "Desconectado").font(.caption).foregroundStyle(.secondary) }
        }
    }
}

/// One row per disk: its role, whether it is here, and every flow that uses it. A disk no flow uses says so.
struct DiskFlowMap: View {
    @Bindable var model: Model
    @Environment(\.creatorPalette) private var palette
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(model.diskUses.enumerated()), id: \.offset) { _, row in
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        Circle().fill(row.disk?["online"].bool == true ? Color.green : Color.secondary.opacity(0.5)).frame(width: 8, height: 8)
                        Text(row.disk?["name"].string ?? String(localized: "Sin elegir")).font(.headline)
                            .foregroundStyle(row.disk == nil ? palette.warning : Color.primary)
                        if let disk = row.disk {
                            Text(roleLabel(disk["role"].string)).font(.caption).foregroundStyle(.secondary)
                            Spacer()
                            Text(disk["online"].bool ? "Conectado" : "Desconectado").font(.caption).foregroundStyle(.secondary)
                        } else {
                            Text("Un flujo lo necesita y no hay disco registrado elegido").font(.caption).foregroundStyle(.secondary)
                            Spacer()
                        }
                    }
                    if row.uses.isEmpty {
                        Text("Ningún flujo lo usa.").font(.caption).foregroundStyle(.secondary)
                    }
                    ForEach(Array(row.uses.enumerated()), id: \.offset) { _, use in
                        Button { model.flowSelection = use.flow.id } label: {
                            HStack(spacing: 8) {
                                Image(systemName: use.flow.symbol).frame(width: 16).foregroundStyle(.secondary)
                                Text(use.flow.title)
                                Text(verbatim: use.use).font(.caption).foregroundStyle(.secondary)
                                Spacer(minLength: 0)
                            }.contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                }
                .modifier(Panel())
            }
        }
    }
    private func roleLabel(_ role: String) -> String {
        switch role {
        case "archive": String(localized: "Respaldo")
        case "work": String(localized: "Trabajo")
        default: role
        }
    }
}

extension Model {
    func loadRecipe() {
        guard recipeSummary == nil else { return }
        Task {
            do { recipeSummary = try await oneShot("recipe", [:]) }
            catch { recipeSummary = nil }
        }
    }
}

/// What the effective recipe recognizes, read from the engine: card families, devices and mission flows.
struct RecipeRecognition: View {
    let recipe: JSONValue
    @Environment(\.creatorPalette) private var palette
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Lo que reconoce").font(.headline)
                Spacer()
                Text(recipe["name"].string).font(.caption).foregroundStyle(.secondary)
            }
            row(String(localized: "Tarjetas"), "sdcard", recipe["cards"].array.map { $0["label"].string })
            row(String(localized: "Dispositivos"), "cpu", recipe["devices"].array.map { $0["label"].string })
            row(String(localized: "Misiones"), "map", recipe["missions"].array.map { $0["label"].string })
            let confirmed = Int(recipe["confirmed_devices"].double)
            if confirmed > 0 {
                Text("Dispositivos confirmados: \(confirmed)").font(.caption).foregroundStyle(.secondary)
            }
            Text("Reglas de la receta; agregar una cámara es agregar datos, no código. Las garantías de copia y verificación no se editan.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(12)
        .background(palette.accentSoft.opacity(0.4), in: palette.control)
    }
    private func row(_ title: String, _ symbol: String, _ items: [String]) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Label(title, systemImage: symbol).font(.callout.weight(.medium)).frame(width: 130, alignment: .leading)
            Text(items.filter { !$0.isEmpty }.joined(separator: " · ")).font(.callout).foregroundStyle(.secondary)
        }
    }
}

/// A line of stages with branches, not a free canvas: these flows are linear with one fork.
struct FlowPipeline: View {
    let flow: ProductFlow
    private let blockHeight: CGFloat = 112, spacing: CGFloat = 14, connector: CGFloat = 34
    private var height: CGFloat {
        let most = CGFloat(flow.stages.map(\.count).max() ?? 1)
        return most * blockHeight + (most - 1) * spacing
    }
    var body: some View {
        GeometryReader { geometry in
            let width = FlowGeometry.blockWidth(available: geometry.size.width, stages: flow.stages.count, connector: connector, range: 128...210)
            ScrollView(.horizontal) {
                HStack(spacing: 0) {
                    ForEach(Array(flow.stages.enumerated()), id: \.offset) { index, stage in
                        if index > 0 {
                            FlowConnector(from: flow.stages[index - 1], to: stage, blockHeight: blockHeight, spacing: spacing, height: height)
                                .frame(width: connector, height: height)
                        }
                        VStack(spacing: spacing) {
                            ForEach(stage) { block in FlowBlockView(block: block).frame(width: width, height: blockHeight) }
                        }.frame(height: height)
                    }
                }
            }.scrollIndicators(.automatic)
        }.frame(height: height + 6)
    }
}

struct FlowConnector: View {
    let from: [FlowBlock], to: [FlowBlock]
    let blockHeight: CGFloat, spacing: CGFloat, height: CGFloat
    @Environment(\.creatorPalette) private var palette
    var body: some View {
        Canvas { context, size in
            let starts = FlowGeometry.centers(count: from.count, blockHeight: blockHeight, spacing: spacing, height: height)
            let ends = FlowGeometry.centers(count: to.count, blockHeight: blockHeight, spacing: spacing, height: height)
            for (start, source) in zip(starts, from) {
                for (end, target) in zip(ends, to) {
                    var line = Path()
                    line.move(to: CGPoint(x: 0, y: start))
                    line.addCurve(to: CGPoint(x: size.width - 4, y: end),
                                  control1: CGPoint(x: size.width * 0.55, y: start),
                                  control2: CGPoint(x: size.width * 0.45, y: end))
                    let pending = source.step == .missing || target.step == .missing
                    context.stroke(line, with: .color(palette.ink.opacity(pending ? 0.25 : 0.45)), style: StrokeStyle(lineWidth: 1.4, lineCap: .round, dash: pending ? [3, 4] : []))
                    var tip = Path()
                    tip.move(to: CGPoint(x: size.width - 8, y: end - 3.5))
                    tip.addLine(to: CGPoint(x: size.width - 2, y: end))
                    tip.addLine(to: CGPoint(x: size.width - 8, y: end + 3.5))
                    context.stroke(tip, with: .color(palette.ink.opacity(pending ? 0.25 : 0.45)), style: StrokeStyle(lineWidth: 1.4, lineCap: .round, lineJoin: .round))
                }
            }
        }
        .accessibilityHidden(true)
    }
}

struct FlowBlockView: View {
    let block: FlowBlock
    @Environment(\.creatorPalette) private var palette
    private var missing: Bool { block.step == .missing }
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Image(systemName: block.symbol).foregroundStyle(missing ? Color.secondary : palette.accentText).frame(width: 16)
                Text(verbatim: block.title).font(.callout.weight(.semibold)).lineLimit(2).fixedSize(horizontal: false, vertical: true)
            }
            if !block.detail.isEmpty {
                Text(verbatim: block.detail).font(.caption).foregroundStyle(.secondary).lineLimit(3).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            Label { Text(block.step.title).lineLimit(2).fixedSize(horizontal: false, vertical: true) } icon: { Image(systemName: block.step.symbol) }
                .font(.caption2).foregroundStyle(.secondary)
        }
        .padding(10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(missing ? Color.clear : palette.raised.opacity(0.45), in: palette.panel)
        .overlay {
            palette.panel
                .stroke(palette.ink.opacity(missing ? 0.25 : 0.1), style: StrokeStyle(lineWidth: 1, dash: missing ? [4, 3] : []))
        }
        .accessibilityElement(children: .combine)
        .help([block.detail, block.recognizes.isEmpty ? "" : String(localized: "Reconoce: \(block.recognizes.joined(separator: " · "))")]
            .filter { !$0.isEmpty }.joined(separator: "\n"))
    }
}

struct FlowLegend: View {
    var body: some View {
        HStack(spacing: 14) {
            ForEach([FlowStep.automatic, .confirmed, .manual, .missing], id: \.symbol) { step in
                Label { Text(step.title) } icon: { Image(systemName: step.symbol) }
            }
        }.font(.caption2).foregroundStyle(.secondary)
    }
}

/// One row per profile: which folder means «published», and what that leaves due, waiting and already backed up.
struct FinalsRetirementSettings: View {
    let clipperAvailable: Bool
    @AppStorage("retireClipperWithCloseout") private var retire = false
    @AppStorage("trashEditorWithCloseout") private var trash = false
    @AppStorage("retireClipperAfterPublication") private var waitForPublication = false

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Nu9veSectionHeader("Retiro editorial de Clipper")
            Label(clipperAvailable ? "Clipper disponible" : "Clipper no detectado",
                  systemImage: clipperAvailable ? "checkmark.circle" : "questionmark.circle")
                .font(.caption).foregroundStyle(.secondary)
            Toggle("Retirar edición de Clipper al completar", isOn: $retire)
            if retire {
                Toggle("Esperar a que se publiquen todas las entregas", isOn: $waitForPublication)
                Toggle("Enviar la carpeta editorial a la Papelera", isOn: $trash)
            }
        }
        .toggleStyle(.checkbox).font(.callout)
        .modifier(Panel())
    }
}

struct FinalsFolders: View {
    @Bindable var model: Model
    private var groups: [JSONValue] { model.finals?["groups"].array ?? [] }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Nu9veSectionHeader("Carpetas de finales")
                if !(model.finals?["archive"].string ?? "").isEmpty { Text("contra \(model.finals?["archive"].string ?? "")").font(.caption).foregroundStyle(.secondary) }
                Spacer()
                if model.finalsChecking { ProgressView().controlSize(.small) }
                Button { model.checkFinals(force: true) } label: { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(.borderless).help("Comprobar de nuevo").accessibilityLabel("Comprobar de nuevo").disabled(model.finalsChecking || model.busy)
            }
            if groups.isEmpty {
                Text(model.finalsChecking ? "Comparando nombres y tamaños…" : "Conecta el disco de edición y el respaldo para compararlos.").font(.caption).foregroundStyle(.secondary)
            } else {
                Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 8) {
                    GridRow {
                        Text("Perfil"); Text("Carpeta de publicados"); Text("Por respaldar"); Text("Esperan publicarse"); Text("Ya en respaldo"); Color.clear.frame(width: 1, height: 1)
                    }.font(.caption).foregroundStyle(.secondary)
                    Divider().gridCellUnsizedAxes(.horizontal)
                    ForEach(groups, id: \.["folder"].string) { group in
                        GridRow {
                            Button(model.profileName(group["profile"].string)) { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: group["folder"].string)]) }
                                .buttonStyle(.link).help("Mostrar en Finder")
                            Menu {
                                Button("Detectar automáticamente") { model.setFinalsFolder(group["profile"].string, nil) }
                                Button("Ninguna") { model.setFinalsFolder(group["profile"].string, "") }
                                Divider()
                                ForEach(group["subfolders"].array.map(\.string), id: \.self) { name in
                                    Button(name) { model.setFinalsFolder(group["profile"].string, name) }
                                }
                            } label: {
                                Label { group["published_folder"].string.isEmpty ? Text("Ninguna") : Text(verbatim: group["published_folder"].string) } icon: { Image(systemName: "folder") }
                            }
                            .menuStyle(.borderlessButton).fixedSize()
                            .help("Carpeta de publicados")
                            count(group["pending"], group["pending_bytes"])
                            count(group["waiting"], group["waiting_bytes"])
                            count(group["in_archive"], group["in_archive_bytes"])
                            if !group["published_folder"].string.isEmpty && group["pending"].double > 0 {
                                Button("Mover al respaldo…") { model.planFinals(group) }.controlSize(.small).disabled(model.busy)
                            } else { Color.clear.frame(width: 1, height: 1) }
                        }.font(.callout)
                    }
                }
                Text("Se detecta una carpeta llamada subidos, con o sin número (03_subidos). Sin carpeta elegida, todo lo que no esté en el respaldo cuenta como por respaldar. Los masters sueltos van a la carpeta de su año, según el nombre o, si no lo trae, la fecha de creación; las subcarpetas se conservan. Ya en respaldo compara nombre y tamaño, sin leer contenido, y no libera nada.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
    private func count(_ files: JSONValue, _ bytes: JSONValue) -> some View {
        Text(verbatim: files.double > 0 ? "\(Int(files.double)) · \(bytesLabel(bytes.double))" : "—").monospacedDigit().foregroundStyle(files.double > 0 ? Color.primary : Color.secondary)
    }
}
