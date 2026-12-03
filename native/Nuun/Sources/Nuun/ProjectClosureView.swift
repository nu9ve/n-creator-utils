import SwiftUI
import NuunCore
import Nu9veActionProgress

extension Model {
    func closureDestination(_ role: String) -> String {
        let configured = profiles.first { $0["id"].string == closureProject?["profile"].string }?[role].string ?? ""
        if !configured.isEmpty { return configured }
        return role == "archive" ? archive : work
    }

    var suggestedProjectClosures: [JSONValue] {
        let settled = Set(projectClosures.filter { $0["needs_release"].bool || $0["released"] != .null }.map { $0["id"].string })
        return (finals?["closure_suggestions"].array ?? []).filter { !settled.contains($0["id"].string) }
    }

    func openProjectClosure(_ item: JSONValue, stored: JSONValue? = nil) {
        guard !busy else { return }
        closureProject = item
        closureSettings = .object([:]); closureCandidates = []; closureDeliveries = []; closureGroup = []; stopAction(.closure); actionMonitors[.closure] = nil
        let id = item["project_id"].string.isEmpty ? item["id"].string : item["project_id"].string
        closureStop = nil
        closurePlan = stored ?? releaseHistory.filter { $0["closure_project_id"].string == id && $0["state"].string != "completed" }.max { $0["created_at"].string < $1["created_at"].string }
        showClosure = true
        operation(String(localized: "Buscando finales del proyecto"), scope: .space) {
            let data = try await self.client!.call("closure_candidates", ["project_id": item["project_id"].string.isEmpty ? item["id"] : item["project_id"]])
            self.closureCandidates = data["files"].array
            self.closureTruncated = data["truncated"].bool
            self.closureDeliveries = data["deliveries"].array
            self.closureGroup = data["group"].array
            self.closureSettings = data["settings"]
        }
    }
    /// The person confirms two projects are one work (a re-recording); it moves no media and changes any open review.
    func linkProjects(_ item: JSONValue, with otherID: String, linked: Bool = true) {
        let id = item["project_id"].string.isEmpty ? item["id"].string : item["project_id"].string
        linkingProject = otherID
        operation(linked ? String(localized: "Vinculando proyectos") : String(localized: "Desvinculando proyectos"), scope: .space) {
            defer { self.linkingProject = "" }
            _ = try await self.client!.call("closure_link", ["project_id": .string(id), "other_id": .string(otherID), "linked": .bool(linked)])
            // Read the projects again inside the same step, so the row changes as the indicator goes away.
            if let data = try? await self.reader?.call("capture_overview", ["override": .string(self.captureRoot)]) {
                self.projectIndex = data["projects"].array
            }
            self.message = linked ? String(localized: "Proyectos vinculados; no se movió media") : String(localized: "Proyectos desvinculados; no se movió media")
        }
    }
    /// «Respaldar transcripciones»: Clipper exports, nüün copies and verifies them into MEDIA. Nothing is deleted.
    func backupTranscripts(_ item: JSONValue) {
        let id = item["project_id"].string.isEmpty ? item["id"].string : item["project_id"].string
        operation(String(localized: "Respaldando transcripciones"), scope: .space) {
            let result = try await self.client!.call("transcripts_backup", ["project_id": .string(id), "archive": .string(self.archive)])
            let copied = Int(result["copied"].double), adopted = Int(result["adopted"].double)
            self.message = String(localized: "Transcripciones: \(copied) respaldadas, \(adopted) ya estaban en MEDIA")
            if !result["notes"].array.isEmpty { self.error = result["notes"].array.map(\.string).prefix(3).joined(separator: "\n") }
        }
    }
    func findClosureFinals(_ query: String) {
        guard let item = closureProject else { return }
        operation(String(localized: "Buscando finales del proyecto"), scope: .space) {
            let data = try await self.client!.call("closure_candidates", ["project_id": item["project_id"].string.isEmpty ? item["id"] : item["project_id"], "query": .string(query)])
            self.closureCandidates = data["files"].array
            self.closureTruncated = data["truncated"].bool
        }
    }
    func saveProjectClosure(required: Set<String>, noMore: Bool, published: Bool, finals: [JSONValue], profileDefault: Bool, review: Bool, releaseWork: Bool = true, backupOnly: Bool = false, retireClipper: Bool = false, trashEditor: Bool = false) {
        guard let item = closureProject else { return }
        let id = item["project_id"].string.isEmpty ? item["id"] : item["project_id"]
        operation(review ? String(localized: "Preparando revisión del cierre") : String(localized: "Guardando entregas"), scope: .space) {
            self.closureReviewing = review
            defer { self.closureReviewing = false }
            self.closurePlan = nil
            self.closureStop = nil
            self.closureSettings = try await self.client!.call("closure_save", ["project_id": id, "required": .array(required.sorted().map { .string($0) }),
                "no_more": .bool(noMore), "published": .bool(published), "finals": .array(finals), "profile_default": .bool(profileDefault)])
            if review {
                // Lower case: the engine refuses an id outside the pattern of nu9ve-action-v1 §1.
                let reviewID = newProgressID()
                self.startAction(.closure, reviewID)
                defer { self.stopAction(.closure) }
                do {
                    self.closurePlan = try await self.client!.call("closure_plan", ["project_id": id, "archive": .string(self.closureDestination("archive")), "work": .string(self.closureDestination("work")), "release_work": .bool(releaseWork), "backup_only": .bool(backupOnly), "retire_clipper": .bool(retireClipper), "trash_editor": .bool(trashEditor), "review_id": .string(reviewID)])
                } catch let error as BackendFailure where error.code == "cancelled" {
                    self.message = String(localized: "Revisión cancelada")
                    return
                }
                self.message = String(localized: "Cierre listo para revisar; no se ha movido ni borrado media")
            } else {
                self.message = String(localized: "Entregas guardadas; no se ha movido ni borrado media")
            }
            self.closureDeliveries = (try? await self.client!.call("closure_deliveries", ["project_id": id]).array) ?? self.closureDeliveries
        }
    }
    func applyProjectClosure() {
        guard let reviewed = closurePlan else { return }
        closureStop = nil
        operation(String(localized: "Respaldando finales y liberando trabajo"), scope: .space) {
            self.closureApplying = true
            self.startAction(.closure, reviewed["id"].string)
            // Fase 4b: a window left as a window shrinks to `processing` while it copies and releases.
            self.beginPageProcessing(String(localized: "Completando \(reviewed["title"].string.isEmpty ? self.closureProject?["title"].string ?? "" : reviewed["title"].string)"), slot: .closure)
            defer { self.closureApplying = false; self.endPageProcessing(); self.stopAction(.closure) }
            do {
                self.closurePlan = try await self.client!.call("closure_apply", ["plan_id": reviewed["id"], "digest": reviewed["digest"], "confirm_discard": .bool(true)])
            } catch {
                self.closureStop = ActionStop(error)
                throw error
            }
            if let result = self.closurePlan, result["closure_settings"] != .null { self.closureSettings = result["closure_settings"] }
            self.closureDeliveries = (try? await self.client!.call("closure_deliveries", ["project_id": reviewed["closure_project_id"]]).array) ?? self.closureDeliveries
            if reviewed["closure_backup_only"].bool {
                self.message = String(localized: "Entregas respaldadas; las copias de trabajo siguen en su sitio")
            } else {
                self.message = reviewed["closure_finish"] == .bool(false) ? String(localized: "Finales publicados respaldados") : String(localized: "Proyecto completado")
            }
            self.captureChanged([])
            self.finalsCheckedAt = nil
        }
    }
}

struct ProjectClosureSheet: View {
    @Environment(\.creatorPalette) private var palette
    @Bindable var model: Model
    @Environment(\.closeSheet) private var dismiss
    @State private var required: Set<String> = []
    @State private var noMore = false
    @State private var profileDefault = false
    @AppStorage("retireClipperWithCloseout") private var retireClipper = false
    @AppStorage("trashEditorWithCloseout") private var trashEditor = false
    @AppStorage("retireClipperAfterPublication") private var waitForPublication = false
    @State private var picked: [String: JSONValue] = [:]
    @State private var query = ""
    @State private var showOtherMatches = false
    @State private var showFinalActions = true
    private let roles: [(String, LocalizedStringKey)] = [("horizontal", "Horizontal"), ("vertical", "Vertical"), ("thumbnail", "Thumbnail"), ("auxiliary", "Auxiliar")]
    private var title: String {
        guard let item = model.closureProject else { return "" }
        return item["project"].string.isEmpty ? item["title"].string : item["project"].string
    }
    private func key(_ value: JSONValue) -> String { value["volume_id"].string + "|" + value["path"].string }
    private var rows: [JSONValue] {
        let listed = Set(model.closureCandidates.map(key))
        let visible = model.closureCandidates.filter { showOtherMatches || $0["suggested"].bool || picked[key($0)] != nil }
        return picked.values.filter { !listed.contains(key($0)) }.sorted { key($0) < key($1) } + visible
    }
    /// Roles chosen here plus those of linked projects: a re-recording's final can cover this project's requirement.
    private var selectedTypes: Set<String> {
        Set(picked.values.map { $0["role"].string } + model.closureGroup.flatMap { $0["finals"].array.map { $0["role"].string } }).subtracting(["auxiliary"])
    }
    private var missing: Set<String> { required.subtracting(selectedTypes) }
    private var hasPublishedWork: Bool {
        picked.values.contains { value in
            value["published"].bool && model.volume(value["volume_id"].string)?["role"].string == "work"
        }
    }
    private var ready: Bool { noMore && !required.isEmpty && missing.isEmpty }
    private var retirementWaiting: Bool {
        retireClipper && waitForPublication && picked.values.contains { !$0["published"].bool }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            PageHeader(title: "Completar y liberar", subtitle: LocalizedStringKey(title))
            ErrorBanner(model: model)
            if model.closureReviewing {
                ActionProgressScreen(model.actionSnapshot(.closure), title: "Preparando revisión del cierre",
                                     note: "nüün está leyendo los archivos para verificar sus huellas. Las copias y retiradas empiezan al aplicar el plan.")
            } else if model.closureApplying {
                ActionProgressScreen(model.actionSnapshot(.closure), title: "Completando y liberando",
                                     note: "Cada entrega se copia y se verifica antes de retirar su copia de edición. Puedes pausar; lo verificado se conserva.")
            } else if let plan = model.closurePlan {
                review(plan)
            } else {
                form
            }
            Divider()
            HStack {
                Button("Cerrar") { dismiss() }.keyboardShortcut(.cancelAction).disabled(model.busy)
                Spacer()
                if model.busy {
                    if !model.closureReviewing && !model.closureApplying {
                        ProgressView().controlSize(.small)
                        Text(model.message).font(.caption).lineLimit(2)
                    }
                    Button(model.closureReviewing ? "Cancelar revisión" : "Pausar") { model.client?.cancel() }
                } else if let plan = model.closurePlan {
                    if plan["already_complete"].bool {
                        Button("Editar entregas") { model.closurePlan = nil }
                        Text("Nada que aplicar: el proyecto ya está completo").font(.caption).foregroundStyle(palette.muted)
                    } else if plan["state"].string != "completed" || model.closureStop != nil {
                        Button("Editar entregas") { model.closurePlan = nil }
                        Button(ActionStop.applyTitle(model.closureStop, state: plan["state"].string,
                                                     otherwise: model.flowRun?.stage == .review ? "Agregar al recorrido" : applyTitle(plan)),
                               role: plan["entries"].array.isEmpty && plan["clipper_retirements"].array.isEmpty ? nil : .destructive) {
                            if model.flowRun?.stage == .review { model.addClosureToFlowRun(plan) }
                            else { model.applyProjectClosure() }
                        }
                            .buttonStyle(CreatorButtonStyle(prominent: true))
                            .disabled(!plan["consumers"]["blockers"].array.isEmpty && plan["clipper_retirements"].array.isEmpty)
                    }
                } else {
                    Button("Guardar") { save(review: false) }.disabled(required.isEmpty)
                    Button("Sólo respaldar…") { save(review: true, releaseWork: false, backupOnly: true) }
                        .disabled(picked.isEmpty || model.closureDestination("archive").isEmpty || model.closureDestination("work").isEmpty)
                    Button("Respaldar publicados…") { save(review: true, releaseWork: false) }
                        .disabled(required.isEmpty || !hasPublishedWork || model.closureDestination("archive").isEmpty || model.closureDestination("work").isEmpty)
                    Button("Preparar revisión…") { save(review: true) }
                        .buttonStyle(CreatorButtonStyle(prominent: true)).disabled(!ready || retirementWaiting || model.closureDestination("archive").isEmpty || model.closureDestination("work").isEmpty)
                }
            }
        }
        .padding(20).frame(minWidth: 560, idealWidth: 820, maxWidth: 820, minHeight: 440, idealHeight: 680, maxHeight: 680)
        .interactiveDismissDisabled(model.busy)
        .onChange(of: model.closureSettings) { _, config in load(config) }
        .onAppear { load(model.closureSettings); query = title }

    }
    private func applyTitle(_ plan: JSONValue) -> LocalizedStringKey {
        if plan["closure_backup_only"].bool { return "Respaldar entregas" }
        if !plan["entries"].array.isEmpty || !plan["clipper_regenerable"].array.isEmpty {
            return plan["closure_finish"] == .bool(false) ? "Respaldar y liberar" : "Completar y liberar"
        }
        return plan["closure_copies"].array.isEmpty ? "Completar proyecto" : "Respaldar y completar"
    }
    /// The project's last applied closeout, if any: reopening shows what already happened first.
    private var lastClosure: JSONValue? {
        let item = model.closureProject ?? .null
        let id = item["project_id"].string.isEmpty ? item["id"].string : item["project_id"].string
        return model.releaseHistory.filter { $0["closure_project_id"].string == id && $0["state"].string == "completed" && $0["closure_finish"].bool }
            .max { $0["created_at"].string < $1["created_at"].string }
    }
    /// Finals still on the editing disk and not yet published, as the engine reads them (the Projects row uses the same list).
    private var awaitingPublication: [JSONValue] { model.closureDeliveries.filter { $0["state"].string == "awaiting" } }
    /// Published on the editing disk (or moved into the published folder): «Respaldar publicados…» finishes them.
    private var publishedOnWork: [JSONValue] { model.closureDeliveries.filter { ["published", "moved"].contains($0["state"].string) } }
    private var movedDeliveries: [JSONValue] { model.closureDeliveries.filter { $0["state"].string == "moved" } }
    @ViewBuilder private var closedSummary: some View {
        if let last = lastClosure {
            let waiting = awaitingPublication
            let names = waiting.map(\.["name"].string)
            VStack(alignment: .leading, spacing: 6) {
                Label {
                    Text("Cierre aplicado el \(String(last["created_at"].string.prefix(10))) · \(last["entries"].array.count + clipperDeleted(last).files) archivos retirados · \(bytesLabel(last["bytes"].double + clipperDeleted(last).bytes)) liberados")
                } icon: { Image(systemName: "checkmark.seal.fill").foregroundStyle(palette.success) }
                .font(.callout.weight(.medium))
                if !publishedOnWork.isEmpty {
                    Text("\(publishedOnWork.count) entregas publicadas esperan «Respaldar publicados…» para retirar su copia de edición.")
                        .font(.caption).foregroundStyle(palette.info)
                }
                if waiting.isEmpty && publishedOnWork.isEmpty {
                    Text("No queda nada por liberar: las entregas están publicadas y respaldadas.").font(.caption).foregroundStyle(palette.muted)
                } else if !waiting.isEmpty {
                    Text("\(waiting.count) entregas siguen en edición, esperando publicarse: \(names.prefix(3).joined(separator: ", "))\(names.count > 3 ? "…" : "")")
                        .font(.caption)
                    Text("Ya están respaldadas. Cuando las publiques, «Respaldar publicados…» retira su copia de edición; no hace falta preparar el cierre otra vez.")
                        .font(.caption).foregroundStyle(palette.muted)
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(palette.raised, in: palette.panel)
        }
    }
    private var form: some View {
        VStack(alignment: .leading, spacing: 10) {
            closedSummary
            if !model.closureGroup.isEmpty {
                Label("Cierre conjunto con \(model.closureGroup.map(\.["title"].string).joined(separator: ", ")): sus entregas cuentan para los requisitos y sus intermedios entran en la revisión. Cada entrega conserva su proyecto.", systemImage: "link")
                    .font(.caption).foregroundStyle(palette.info)
            }
            if !movedDeliveries.isEmpty {
                Label("\(movedDeliveries.count) entregas se movieron a la carpeta de publicados. La selección usa su nueva ubicación como publicada; se guarda al guardar o respaldar.", systemImage: "arrow.right.doc.on.clipboard")
                    .font(.caption).foregroundStyle(palette.info)
            }
            DisclosureGroup("Requisitos del perfil") {
                HStack {
                    ForEach(roles.filter { $0.0 != "auxiliary" }, id: \.0) { role, label in
                        Toggle(label, isOn: Binding(get: { required.contains(role) }, set: { if $0 { required.insert(role) } else { required.remove(role) } })).toggleStyle(.checkbox)
                    }
                }
                Toggle("Usar estos requisitos como predeterminados del perfil", isOn: $profileDefault).font(.caption)
            }
            if !missing.isEmpty {
                HStack(spacing: 6) {
                    Text("Faltan tipos de entrega en la selección").fontWeight(.medium)
                    ForEach(roles.filter { missing.contains($0.0) }, id: \.0) { _, label in
                        Text(label).fontWeight(.medium)
                    }
                }.font(.caption).foregroundStyle(palette.warning)
                if noMore && !selectedTypes.isEmpty {
                    Button("Usar los tipos elegidos para este proyecto") {
                        required = selectedTypes
                        profileDefault = false
                    }.buttonStyle(.link).font(.caption)
                }
            }
            HStack {
                TextField("Buscar finales por nombre", text: $query).onSubmit(search)
                Button("Buscar", action: search)
                Menu {
                    Button("Elegir todos los visibles") { select(rows) }
                    Button("Quitar selección visible") { for item in rows { picked.removeValue(forKey: key(item)) } }
                } label: { Text("\(picked.count) elegidos") }
                .fixedSize()
                .disabled(rows.isEmpty)
            }
            Text("La selección reúne las entregas del proyecto. Cada archivo conserva su estado de publicación.")
                .font(.caption).foregroundStyle(.secondary)
            if !showOtherMatches && model.closureCandidates.contains(where: { !$0["suggested"].bool && picked[key($0)] == nil }) {
                Button("Ver otras coincidencias") { showOtherMatches = true }.buttonStyle(.link).font(.caption)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(roles, id: \.0) { role, label in
                        let items = rows.filter { (picked[key($0)] ?? $0)["role"].string == role }
                        if !items.isEmpty { deliveryGroup(label, items: items) }
                    }
                    if rows.isEmpty { Text("Sin coincidencias. Cambia la búsqueda para encontrar los finales.").foregroundStyle(.secondary).padding() }
                }
            }
            if model.closureTruncated { Text("Hay más resultados. Acota la búsqueda para verlos.").font(.caption).foregroundStyle(palette.warning) }
            Toggle("Estas son todas las entregas definitivas", isOn: $noMore).toggleStyle(.checkbox)
            Toggle("Retirar edición de Clipper al completar", isOn: $retireClipper).toggleStyle(.checkbox)
            if retireClipper {
                Toggle("Esperar a que se publiquen todas las entregas", isOn: $waitForPublication).toggleStyle(.checkbox)
                Toggle("Enviar la carpeta editorial a la Papelera", isOn: $trashEditor).toggleStyle(.checkbox)
                if retirementWaiting {
                    Text("Aún quedan entregas por publicar. Puedes respaldarlas mientras esperas.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Text("Primero se respaldan los finales y el manifiesto editorial. La Papelera conserva la carpeta hasta que la vacíes.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Text("El cierre respalda también lo pendiente de publicar y conserva su copia de edición.")
                .font(.caption).foregroundStyle(.secondary)
            Text("Preparar la revisión verifica archivos y muestra las acciones antes de aplicarlas.")
                .font(.caption).foregroundStyle(.secondary)
        }.disabled(model.busy)
    }
    private func search() {
        showOtherMatches = true
        model.findClosureFinals(query)
    }
    private func select(_ items: [JSONValue]) {
        for item in items where picked[key(item)] == nil { picked[key(item)] = item }
    }
    private func update(_ item: JSONValue, field: String, to value: JSONValue) {
        var updated = (picked[key(item)] ?? item).object
        updated[field] = value
        picked[key(item)] = .object(updated)
    }
    private func deliveryGroup(_ label: LocalizedStringKey, items: [JSONValue]) -> some View {
        let chosen = items.compactMap { picked[key($0)] }
        let waiting = chosen.filter { !$0["published"].bool }
        return DisclosureGroup {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Button("Elegir grupo") { select(items) }.disabled(chosen.count == items.count)
                    Menu("Publicación") {
                        Button("Ya publiqué las entregas elegidas") {
                            for item in waiting { update(item, field: "published", to: .bool(true)) }
                        }.disabled(waiting.isEmpty)
                    }
                }.font(.caption)
                ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                    let value = picked[key(item)] ?? item
                    HStack(spacing: 8) {
                        Toggle(isOn: Binding(get: { picked[key(item)] != nil }, set: { if $0 { select([item]) } else { picked.removeValue(forKey: key(item)) } })) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(URL(fileURLWithPath: item["path"].string).lastPathComponent).lineLimit(1).truncationMode(.middle)
                                Text((item["volume"].string.isEmpty ? volumeName(item) : item["volume"].string) + " · " + item["path"].string)
                                    .font(.caption2).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                            }
                        }.toggleStyle(.checkbox)
                        Spacer(minLength: 4)
                        Text(value["published"].bool ? "Publicado" : "Pendiente de publicar").font(.caption).foregroundStyle(.secondary)
                        if picked[key(item)] != nil {
                            Menu {
                                Button(value["published"].bool ? "Quitar marca de publicación" : "Marcar como publicado") {
                                    update(item, field: "published", to: .bool(!value["published"].bool))
                                }
                                Menu("Cambiar tipo") {
                                    ForEach(roles, id: \.0) { role, label in
                                        Button(label) { update(item, field: "role", to: .string(role)) }
                                    }
                                }
                            } label: { Image(systemName: "ellipsis.circle") }
                            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().accessibilityLabel("Opciones de la entrega")
                        }
                    }
                }
            }.padding(.vertical, 6)
        } label: {
            HStack {
                Text(label).font(.headline)
                Spacer()
                Text("\(chosen.count) de \(items.count) elegidos").foregroundStyle(.secondary)
                Text("\(chosen.count - waiting.count) publicados").foregroundStyle(.secondary)
            }.font(.caption)
        }.modifier(Panel(padding: 10))
    }
    private func review(_ plan: JSONValue) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                Label(plan["state"].string == "completed" ? (plan["closure_finish"] == .bool(false) ? "Finales respaldados" : "Proyecto completado") : "Plan de cierre", systemImage: "checkmark.shield").font(.headline)
                if plan["already_complete"].bool {
                    Text("Ya está completo: todo verificado en el respaldo y nada por copiar ni retirar").font(.title3)
                } else if plan["entries"].array.isEmpty && plan["clipper_regenerable"].array.isEmpty {
                    Text("Sin archivos para retirar").font(.title3)
                } else if plan["state"].string == "completed" {
                    Text("\(plan["entries"].array.count + clipperDeleted(plan).files) archivos retirados · \(bytesLabel(plan["bytes"].double + clipperDeleted(plan).bytes))").font(.title3)
                } else {
                    Text("\(plan["entries"].array.count + Int(plan["clipper_files"].double)) archivos para retirar · \(bytesLabel(plan["bytes"].double + plan["clipper_bytes"].double))").font(.title3)
                }
                if plan["closure_group"].array.count > 1 {
                    Label("Cierre conjunto: \(plan["closure_group"].array.map { plan["closure_group_titles"][$0.string].string }.joined(separator: " + "))", systemImage: "link")
                        .font(.callout)
                }
                if plan["closure_finish"] == .bool(false) {
                    Text("Sólo se respaldan y retiran los finales publicados elegidos. Los raws y los intermedios se conservan.").font(.callout)
                } else {
                    Text("Se verifican las fuentes y entregas en el respaldo. Los finales pendientes de publicar conservan su copia de edición.").font(.callout)
                }
                Text("Clipper: el editable se conserva; elimínalo desde Clipper para retirar también su registro. Final Cut y el contenido desconocido se conservan.").font(.caption).foregroundStyle(.secondary)
                ForEach(Array(plan["consumers"]["blockers"].array.enumerated()), id: \.offset) { _, blocker in
                    Label(blocker.string, systemImage: "exclamationmark.triangle").foregroundStyle(palette.warning).textSelection(.enabled)
                }
                if !plan["consumers"]["relinks"].array.isEmpty {
                    Text("Clipper se reenlaza a las copias verificadas durante esta operación; sus colas deben estar libres.").font(.caption)
                }
                finalActions(plan)
                releaseGroup("Copias raw", category: "raw", plan: plan)
                releaseGroup("Intermedios", category: "intermediate", plan: plan)
                if !plan["clipper_retirements"].array.isEmpty {
                    DisclosureGroup("Retiro editorial de Clipper") {
                        ForEach(plan["clipper_retirements"].array, id: \.["destination"].string) { editor in
                            VStack(alignment: .leading) {
                                Text(verbatim: editor["source"].string)
                                Text(verbatim: editor["destination"].string).foregroundStyle(.secondary)
                                if editor["trash"] != .null {
                                    DisclosureGroup("Carpeta editorial a la Papelera") {
                                        ForEach(editor["trash"]["entries"].object.keys.sorted(), id: \.self) { path in
                                            Text(verbatim: path).textSelection(.enabled)
                                        }
                                    }
                                    Text(verbatim: editor["trash"]["folder"].string).foregroundStyle(.secondary)
                                }
                            }.font(.caption)
                        }
                        Text("Después del retiro se vuelven a comprobar las dependencias antes de liberar archivos.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                ForEach(plan["clipper_trashed"].array, id: \.["path"].string) { folder in
                    Label(folder["source"].string, systemImage: "trash").font(.caption)
                }
                clipperGroups(plan)
                transcriptGroup(plan)
                DisclosureGroup("Conservar") {
                    ForEach(Array((plan["preserved"].array + plan["retained_editors"].array + plan["transcripts"]["notes"].array).enumerated()), id: \.offset) { _, value in Text(value.string).font(.caption).textSelection(.enabled) }
                }
                if !plan["metadata_backup_error"].string.isEmpty { Label(plan["metadata_backup_error"].string, systemImage: "exclamationmark.triangle").foregroundStyle(palette.warning) }
                if plan["state"].string == "completed" {
                    // U3: the catalog backup written after the closeout, on the archive disk.
                    ReceiptLink(model: model, volume: plan["archive_id"].string,
                                path: plan["metadata_backup"]["path"].string.isEmpty ? "" : plan["metadata_backup"]["path"].string + ".json")
                } else if !plan["already_complete"].bool {
                    ActionStopNote(stop: model.closureStop, state: plan["state"].string)
                }
                if plan["state"].string != "completed" && (plan["entries"].array.contains(where: { $0["category"].string == "intermediate" }) || !plan["clipper_regenerable"].array.isEmpty) {
                    // User decision 2026-11-07: the reviewed list plus the apply button is the consent; no extra checkbox.
                    Text("Al completar se descartan los intermedios de la lista, sin respaldo. Revisa que ninguna otra edición los necesite.")
                        .font(.caption).foregroundStyle(palette.muted)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }
    private func finalActions(_ plan: JSONValue) -> some View {
        let finals = plan["closure_finals"].array.filter { $0["role"].string != "source" }
        let archive = model.volume(plan["archive_id"].string)?["name"].string ?? String(localized: "Respaldo")
        return DisclosureGroup("Entregas y respaldo", isExpanded: $showFinalActions) {
            ForEach(Array(finals.enumerated()), id: \.offset) { _, final in
                let path = final["original"]["path"].string
                let action = finalAction(final, plan: plan)
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text(URL(fileURLWithPath: path.isEmpty ? final["archive_path"].string : path).lastPathComponent)
                        Spacer()
                        actionBadge(action.0, icon: action.1, color: action.2)
                    }.font(.caption)
                    Text(verbatim: archive + " · " + final["archive_path"].string)
                        .font(.caption2).foregroundStyle(.secondary).textSelection(.enabled)
                }.padding(.vertical, 3)
            }
        }
    }
    private func finalAction(_ final: JSONValue, plan: JSONValue) -> (LocalizedStringKey, String, Color) {
        let completed = plan["state"].string == "completed"
        let copies = final["copy_required"] == .null ? plan["closure_copies"].array.contains { transfer in
            transfer["preview"].array.contains { $0["archive_path"].string.hasSuffix("/" + final["archive_path"].string) }
        } : final["copy_required"].bool
        if final["keep_work"].bool {
            return !completed && copies
                ? ("Respaldar · conservar en edición", "doc.on.doc", palette.info)
                : ("Ya en respaldo · conservar en edición", "checkmark.circle", palette.success)
        }
        let original = final["original"]
        let removal = plan["entries"].array.first {
            $0["category"].string == "final" && $0["archive_path"] == final["archive_path"] &&
            (original["path"].string.isEmpty || (original["volume_id"] == plan["work_id"] && $0["path"] == original["path"]))
        }
        if let removal {
            if completed || plan["cleaned"][removal["path"].string].string == "done" {
                return ("Respaldado · copia de edición retirada", "checkmark.circle", palette.success)
            }
            let label: LocalizedStringKey = copies ? "Respaldar · retirar de edición" : "Ya en respaldo · retirar de edición"
            return (label, "arrow.right.circle", palette.warning)
        }
        return ("Ya en respaldo · sin cambios", "checkmark.circle", palette.success)
    }
    private func actionBadge(_ title: LocalizedStringKey, icon: String, color: Color) -> some View {
        Label(title, systemImage: icon)
            .font(.caption.weight(.medium)).foregroundStyle(color)
            .padding(.horizontal, 7).padding(.vertical, 3)
            .background(palette.raised, in: palette.pill)
    }
    /// Clipper's own reviewed list of regenerable files, one group per category; Clipper deletes them, never nüün.
    /// Clipper's current transcripts, copied and verified into MEDIA next to their video before anything is released.
    @ViewBuilder private func transcriptGroup(_ plan: JSONValue) -> some View {
        let all = plan["transcripts"]["entries"].array
        if !all.isEmpty {
            let pending = all.filter { $0["action"].string != "archived" }
            let done = plan["transcripts_result"]
            DisclosureGroup {
                ForEach(Array(all.enumerated()), id: \.offset) { _, entry in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(URL(fileURLWithPath: entry["path"].string).lastPathComponent).font(.caption)
                        Text(verbatim: "MEDIA · " + entry["target"].string).font(.caption2).foregroundStyle(.secondary).textSelection(.enabled)
                    }.padding(.vertical, 2)
                }
            } label: {
                HStack {
                    Text("Transcripciones de Clipper")
                    Spacer()
                    Text("\(all.count) archivos · \(bytesLabel(all.reduce(0) { $0 + $1["bytes"].double }))").font(.caption).foregroundStyle(.secondary)
                    if done != .null {
                        actionBadge("Respaldadas en MEDIA", icon: "checkmark.circle", color: palette.success)
                    } else if pending.isEmpty {
                        actionBadge("Ya en MEDIA", icon: "checkmark.circle", color: palette.success)
                    } else {
                        actionBadge("Respaldar en MEDIA · \(pending.count)", icon: "doc.on.doc", color: palette.info)
                    }
                }
            }
        }
    }
    @ViewBuilder private func clipperGroups(_ plan: JSONValue) -> some View {
        ForEach(Array(plan["clipper_regenerable"].array.enumerated()), id: \.offset) { _, group in
            let result = plan["clipper_cleaned"][group["project_root"].string]
            ForEach(Array(group["categories"].array.enumerated()), id: \.offset) { _, category in
                let entries = group["entries"].array.filter { $0["category"] == category["id"] }
                DisclosureGroup {
                    ForEach(Array(entries.enumerated()), id: \.offset) { _, entry in
                        Text(entry["path"].string).font(.caption).textSelection(.enabled)
                            .padding(.vertical, 3).frame(maxWidth: .infinity, alignment: .leading)
                    }
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Clipper · \(category["label"].string.isEmpty ? category["id"].string : category["label"].string)")
                            Text(group["editor"].string).font(.caption2).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text("\(Int(category["files"].double)) archivos · \(bytesLabel(category["bytes"].double))")
                            .font(.caption).foregroundStyle(.secondary)
                        if plan["state"].string != "completed" {
                            actionBadge("Clipper los borra", icon: "trash", color: palette.danger)
                        } else if !result["error"].string.isEmpty {
                            actionBadge("Sin borrar", icon: "exclamationmark.triangle", color: palette.warning)
                        } else {
                            actionBadge("Borrados por Clipper", icon: "checkmark.circle", color: palette.success)
                        }
                    }
                }
            }
            if !result["error"].string.isEmpty {
                Label("Clipper no borró sus regenerables: \(result["error"].string)", systemImage: "exclamationmark.triangle")
                    .font(.caption).foregroundStyle(palette.warning).textSelection(.enabled)
            } else if result["skipped_count"].double > 0 {
                Text("Clipper conservó \(Int(result["skipped_count"].double)) archivos que cambiaron desde la revisión.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }
    private func clipperDeleted(_ plan: JSONValue) -> (files: Int, bytes: Double) {
        plan["clipper_cleaned"].object.values.reduce((0, 0)) { ($0.0 + Int($1["deleted_files"].double), $0.1 + $1["deleted_bytes"].double) }
    }
    private func releaseGroup(_ label: LocalizedStringKey, category: String, origin: String = "", plan: JSONValue) -> some View {
        let entries = plan["entries"].array.filter { $0["category"].string == category && $0["origin"].string == origin }
        return Group {
            if !entries.isEmpty {
                DisclosureGroup {
                    ForEach(Array(entries.enumerated()), id: \.offset) { _, entry in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(entry["path"].string).font(.caption).textSelection(.enabled)
                            if category != "intermediate" {
                                Text(entry["archive_path"].string).font(.caption2).foregroundStyle(.secondary).textSelection(.enabled)
                            }
                        }.padding(.vertical, 3).frame(maxWidth: .infinity, alignment: .leading)
                    }
                } label: {
                    HStack {
                        Text(label)
                        Spacer()
                        Text("\(entries.count) archivos · \(bytesLabel(entries.reduce(0) { $0 + $1["stamp"]["size"].double }))")
                            .font(.caption).foregroundStyle(.secondary)
                        if plan["state"].string == "completed" {
                            actionBadge("Retirados", icon: "checkmark.circle", color: palette.success)
                        } else if category == "intermediate" {
                            actionBadge("Descartar sin respaldo", icon: "trash", color: palette.danger)
                        } else {
                            actionBadge("Liberar copia de edición", icon: "arrow.right.circle", color: palette.warning)
                        }
                    }
                }
            } else if origin.isEmpty && plan["closure_finish"].bool && plan["closure_inventory_checked"].bool {
                HStack {
                    Text(label)
                    Spacer()
                    Text("Sin archivos en las rutas revisadas").font(.caption).foregroundStyle(.secondary)
                    actionBadge("Sin acción", icon: "minus.circle", color: palette.muted)
                }
            }
        }
    }
    private func volumeName(_ value: JSONValue) -> String { model.volumes.first { $0["id"] == value["volume_id"] }?["name"].string ?? "" }
    private func load(_ config: JSONValue) {
        required = Set(config["required"].array.map(\.string)); noMore = config["no_more"].bool
        picked = Dictionary(config["finals"].array.map { item in
            var value = item.object
            if value["published"] == nil { value["published"] = .bool(config["published"].bool) }
            if let candidate = model.closureCandidates.first(where: { key($0) == key(item) }), candidate["publication_changed"].bool {
                value["published"] = candidate["published"]
            }
            return (key(item), JSONValue.object(value))
        }, uniquingKeysWith: { _, new in new })
        // The same file moved into the published folder (engine-matched by name, size, mtime and inode): follow it.
        for moved in model.closureDeliveries where moved["state"].string == "moved" {
            guard let old = picked.removeValue(forKey: key(moved)) else { continue }
            var value = old.object
            value["path"] = moved["current_path"]; value["published"] = .bool(true)
            picked[moved["volume_id"].string + "|" + moved["current_path"].string] = .object(value)
        }
        if config["updated_at"].string.isEmpty {
            select(model.closureCandidates.filter {
                $0["suggested"].bool && ($0["published"].bool || $0["role"].string == "vertical" && !$0["archived"].bool)
            })
        }
    }
    private func save(review: Bool, releaseWork: Bool = true, backupOnly: Bool = false) {
        let mayRetire = releaseWork && retireClipper && (!waitForPublication || picked.values.allSatisfy { $0["published"].bool })
        model.saveProjectClosure(required: required, noMore: noMore, published: false,
                                 finals: picked.keys.sorted().compactMap { picked[$0] }, profileDefault: profileDefault, review: review, releaseWork: releaseWork,
                                 backupOnly: backupOnly, retireClipper: mayRetire,
                                 trashEditor: mayRetire && trashEditor)
    }
}
