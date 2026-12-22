import AppKit
import NuMacShell
import Nu9veActionProgress
import SwiftUI
import NuunCore

// Acumulados en disco (docs/features/storage-map.md#acumulados) y perfiles de la suite en esta Mac
// (nu9ve-profile-v1). Fase 1: el escaneo y el plan sólo leen. Fase 2: un grupo revisado va a la Papelera del
// sistema. El motor lo revisa y vuelve a medir justo antes; la app lo mueve con `trashItem` (el motor no puede
// escribir en `~/.Trash`); el motor guarda el recibo. Nunca se borra en definitiva desde aquí.

// MARK: Model

enum AccumulationTrashProgress {
    case checking
    case moving(processed: Int, total: Int, folder: String)
    case recording
}

extension Model {
    func loadAccumulations() async {
        do { accumulations = try await oneShot("storage_accumulations", [:]) }
        catch { self.error = error.localizedDescription }
    }
    func scanAccumulations() {
        guard !accumulationsRunning else { return }
        accumulationsRunning = true
        Task {
            defer { accumulationsRunning = false }
            do {
                accumulations = try await oneShot("storage_accumulations_scan", [:])
                message = String(localized: "Acumulados actualizados; no se movió ni borró nada")
            } catch { self.error = error.localizedDescription }
        }
    }
    func accumulationRoots(_ roots: [String]?) {
        Task {
            do {
                _ = try await oneShot("storage_accumulations_settings", ["roots": roots.map { .array($0.map(JSONValue.string)) } ?? .null])
                await loadAccumulations()
            } catch { self.error = error.localizedDescription }
        }
    }
    func accumulationThreshold(_ bytes: Double) {
        Task {
            do {
                _ = try await oneShot("storage_accumulations_settings", ["internal_min_free_bytes": .integer(Int64(bytes))])
                await loadAccumulations()
            } catch { self.error = error.localizedDescription }
        }
    }
    /// U2: the kinds of the next analysis; nil is every kind (the default). Saved in the catalog; the next scan uses it.
    func accumulationKinds(_ kinds: [String]?) {
        Task {
            do {
                _ = try await oneShot("storage_accumulations_settings", ["kinds": kinds.map { .array($0.map(JSONValue.string)) } ?? .null])
                await loadAccumulations()
            } catch { self.error = error.localizedDescription }
        }
    }
    /// Phase 2, step 1: the group, or the folders marked by hand (`ids`), measured again now, as a plan with its id
    /// and digest. Nothing moves.
    func planAccumulationRelease(_ selection: String, ids: [String]? = nil) {
        operation(ids == nil ? String(localized: "Revisando el grupo") : String(localized: "Revisando las carpetas elegidas"), scope: .settings) {
            self.accumulationReceipt = nil
            var params: [String: JSONValue] = ["selection": .string(selection)]
            if let ids { params["ids"] = .array(ids.map(JSONValue.string)) }
            self.accumulationRelease = try await self.oneShot("storage_accumulations_release_plan", params)
            self.accumulationReleasePicked = ids != nil
            self.message = String(localized: "Grupo listo para revisar; no se movió nada")
        }
    }
    /// Phase 2, steps 2 and 3: the engine checks the confirmations and that nothing changed since the review, the
    /// system Trash takes each folder, and the engine closes the receipt with what really left.
    func applyAccumulationRelease(_ plan: JSONValue, confirmations: Int) {
        guard accumulationPendingReceipt == nil else { return }
        operation(String(localized: "Mandando a la Papelera"), scope: .settings) {
            self.accumulationTrashProgress = .checking
            defer { self.accumulationTrashProgress = nil }
            let reviewed: [String: JSONValue] = ["plan_id": plan["id"], "digest": plan["digest"]]
            let checked = try await self.oneShot("storage_accumulations_release_check",
                                                 reviewed.merging(["confirmations": .integer(Int64(confirmations))]) { $1 })
            if checked["receipt"] != .null {
                await self.showAccumulationReceipt(checked)
                return
            }
            let entries = checked["release"].array
            var trashed: [JSONValue] = []
            for (index, entry) in entries.enumerated() {
                let url = URL(fileURLWithPath: entry["path"].string)
                let folder = url.pathComponents.suffix(2).joined(separator: "/")
                self.accumulationTrashProgress = .moving(processed: index, total: entries.count, folder: folder)
                // The receipt lists a folder that could not move under `kept`.
                if let destination = await moveAccumulationToTrash(url) {
                    trashed.append(.object(["path": entry["path"], "trash_path": .string(destination)]))
                }
            }
            self.accumulationPendingReceipt = reviewed.merging(["trashed": .array(trashed)]) { $1 }
            try await self.recordAccumulationReceipt()
        }
    }

    func retryAccumulationReceipt() {
        operation(String(localized: "Guardando el recibo"), scope: .settings) {
            defer { self.accumulationTrashProgress = nil }
            try await self.recordAccumulationReceipt()
        }
    }

    private func recordAccumulationReceipt() async throws {
        guard let params = accumulationPendingReceipt else { return }
        accumulationTrashProgress = .recording
        let done = try await oneShot("storage_accumulations_released", params)
        accumulationPendingReceipt = nil
        await showAccumulationReceipt(done)
    }

    private func showAccumulationReceipt(_ done: JSONValue) async {
        accumulationRelease = nil
        accumulationReceipt = done
        accumulationTrashProgress = nil
        message = String(localized: "\(bytesLabel(done["receipt"]["moved_bytes"].double)) en la Papelera; se liberan al vaciarla")
        await loadAccumulations()
        await loadCodeAccumulations()
    }

    func loadSuiteProfiles() async {
        suiteProfiles = try? await oneShot("suite_profiles", [:])
    }
    /// Adds the `nuun` entry to nüün's profiles in profiles.json; the person confirmed it in the dialog.
    func registerSuiteProfiles() {
        operation(String(localized: "Registrando perfiles en la suite"), scope: .settings) {
            self.suiteProfiles = try await self.oneShot("suite_profiles_register", ["confirm": .bool(true)])
            self.message = String(localized: "Perfiles de nüün registrados en esta Mac; las entradas de otras apps no cambiaron")
        }
    }
}

/// Finder's Trash call is synchronous. Move one checked folder at a time off the UI thread.
private func moveAccumulationToTrash(_ url: URL) async -> String? {
    await withCheckedContinuation { continuation in
        DispatchQueue.global(qos: .userInitiated).async {
            var destination: NSURL?
            do {
                try FileManager.default.trashItem(at: url, resultingItemURL: &destination)
                continuation.resume(returning: destination?.path ?? "")
            } catch {
                continuation.resume(returning: nil)
            }
        }
    }
}

/// Phase 2: the reviewed group, measured again by the engine. The button is the first confirmation; a group with
/// something that does not come back asks a second time.
struct AccumulationReleaseReview: View {
    @Environment(\.creatorPalette) private var palette
    @Bindable var model: Model
    let plan: JSONValue
    @State private var confirmingTwice = false
    var body: some View {
        let entries = plan["entries"].array
        let twice = plan["confirmations"].double >= 2
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(String(localized: "A la Papelera: \(model.accumulationReleasePicked ? String(localized: "carpetas elegidas") : selectionTitle(plan["selection"].string))")).font(.headline)
                Spacer()
                Text(String(localized: "\(entries.count) carpetas · \(bytesLabel(plan["bytes"].double))")).monospacedDigit()
            }
            Text("Medido otra vez justo ahora. Antes de mover se vuelve a medir: si algo cambió, no se mueve nada.")
                .font(.caption).foregroundStyle(.secondary)
            if plan["not_regenerable"].double > 0 {
                Label(String(localized: "Incluye \(Int(plan["not_regenerable"].double)) que no se regeneran solos. Se pedirá una segunda confirmación."), systemImage: "exclamationmark.shield")
                    .font(.caption).foregroundStyle(palette.warning)
            }
            if plan["changed_since_scan"].double > 0 {
                Label(String(localized: "\(Int(plan["changed_since_scan"].double)) cambiaron desde el escaneo; el tamaño es el de ahora."), systemImage: "arrow.triangle.2.circlepath")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if !plan["gone"].array.isEmpty {
                Text(String(localized: "\(plan["gone"].array.count) ya no estaban en su sitio y quedan fuera.")).font(.caption).foregroundStyle(.secondary)
            }
            List(entries, id: \.["id"].string) { entry in
                HStack {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(entry["path"].string).lineLimit(1).truncationMode(.head).help(entry["path"].string)
                        HStack(spacing: 6) {
                            Text(entry["label"].string)
                            Text("· " + regenTitle(entry["regenerates"].string))
                            if entry["changed_since_scan"].bool { Text("· cambió desde el escaneo") }
                        }.font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text(bytesLabel(entry["stamp"]["bytes_on_disk"].double)).monospacedDigit()
                }
                .contextMenu { Button("Mostrar en Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: entry["path"].string)]) } }
            }.modifier(CreatorListSurface())
            Label("La Papelera no libera espacio hasta vaciarla. Desde ahí puedes devolver cualquier carpeta.", systemImage: "info.circle")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Button("Cancelar") { model.accumulationRelease = nil }.keyboardShortcut(.cancelAction)
                Button("Revisar de nuevo") {
                    model.planAccumulationRelease(plan["selection"].string, ids: model.accumulationReleasePicked ? entries.map(\.["id"].string) : nil)
                }.disabled(model.busy)
                Spacer()
                if model.busy { ProgressView().controlSize(.small) }
                Button(String(localized: "Mandar \(bytesLabel(plan["bytes"].double)) a la Papelera"), systemImage: "trash") {
                    if twice { confirmingTwice = true } else { model.applyAccumulationRelease(plan, confirmations: 1) }
                }
                .buttonStyle(Nu9veButtonStyle(prominent: true)).disabled(model.busy)
            }
        }
        .confirmationDialog("¿Mandar también lo que no se regenera?", isPresented: $confirmingTwice) {
            Button("Mandar a la Papelera", role: .destructive) { model.applyAccumulationRelease(plan, confirmations: 2) }
            Button("Cancelar", role: .cancel) {}
        } message: {
            Text("Hay respaldos o builds que ninguna herramienta vuelve a crear. Quedan en la Papelera hasta que la vacíes.")
        }
    }
}

private struct AccumulationTrashProgressView: View {
    @Environment(\.creatorPalette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let progress: AccumulationTrashProgress

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label {
                Text(title).font(.headline)
            } icon: {
                Image(systemName: "trash").foregroundStyle(palette.warning)
                    .symbolEffect(.pulse, options: .repeating, isActive: !reduceMotion)
            }
            ActionProgressBar(fraction: fraction)
                .accessibilityLabel(Text("Avance del envío a la Papelera"))
            if case let .moving(processed, total, folder) = progress {
                Text(folder).font(.callout).lineLimit(1).truncationMode(.middle).help(folder)
                Text("\(processed) de \(total) carpetas procesadas")
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
        }
    }

    private var title: LocalizedStringKey {
        switch progress {
        case .checking: "Comprobando las carpetas revisadas…"
        case .moving: "Mandando a la Papelera"
        case .recording: "Guardando el recibo"
        }
    }

    private var fraction: Double? {
        guard case let .moving(processed, total, _) = progress, total > 0 else { return nil }
        return Double(processed) / Double(total)
    }
}

/// Phase 2: a compact receipt with a bounded list if some folders stayed behind.
private struct AccumulationReceiptView: View {
    let receipt: JSONValue
    let finish: () -> Void

    var body: some View {
        let r = receipt["receipt"]
        let kept = r["kept"].array
        VStack(alignment: .leading, spacing: 10) {
            Label(String(localized: "\(r["moved"].array.count) carpetas en la Papelera · \(bytesLabel(r["moved_bytes"].double))"), systemImage: "trash")
                .font(.headline)
            Text("El espacio se libera al vaciar la Papelera. Hasta entonces puedes devolver cualquiera desde ahí.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if !kept.isEmpty {
                Text("Siguen en su sitio (\(kept.count)): no se pudieron mover.").font(.callout)
                ScrollView {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(kept, id: \.["id"].string) { entry in
                            Text(entry["path"].string).font(.caption).lineLimit(1).truncationMode(.head)
                                .textSelection(.enabled).help(entry["path"].string)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(height: min(144, CGFloat(kept.count) * 20))
                .scrollBounceBehavior(.basedOnSize)
            }
            HStack {
                Button("Abrir la Papelera") { NSWorkspace.shared.open(FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".Trash")) }
                Spacer()
                Button("Listo", action: finish).keyboardShortcut(.defaultAction)
            }
        }
        .onExitCommand(perform: finish)
    }
}

private func ago(_ text: String) -> String {
    guard let date = ISO8601DateFormatter().date(from: text) else { return "—" }
    return RelativeDateTimeFormatter().localizedString(for: date, relativeTo: Date())
}

/// The kind of an accumulation rule (rules.json), for choosing the analysis.
private func kindTitle(_ kind: String) -> String {
    switch kind {
    case "rust": String(localized: "Rust target/")
    case "js-build": String(localized: "Builds de JS (Next, Turbo)")
    case "node-modules": String(localized: "node_modules/")
    case "python": String(localized: "Entornos y cachés de Python")
    case "xcode": String(localized: "Xcode y SwiftPM")
    case "packaging": String(localized: "Empaquetado (dist/, build/)")
    case "git": String(localized: "Objetos de git")
    case "model-cache": String(localized: "Modelos de ML")
    case "caches": String(localized: "Cachés de apps")
    case "docker": String(localized: "Docker")
    case "app-backups": String(localized: "Respaldos de apps")
    default: kind
    }
}

/// U2: the groups the engine offers to pick at once (plan.selections).
private func selectionTitle(_ id: String) -> String {
    switch id {
    case "previous_builds": String(localized: "Builds anteriores, menos la última")
    case "regenerable_caches": String(localized: "Cachés que se regeneran")
    case "hidden_downloads": String(localized: "Descargas grandes en carpetas ocultas")
    case "everything": String(localized: "Limpiar todo")
    default: id
    }
}
private func selectionNote(_ id: String, days: Int) -> String {
    switch id {
    case "previous_builds": String(localized: "En cada carpeta con builds o respaldos, todas menos la más reciente.")
    case "regenerable_caches": String(localized: "Turbo, .next, node_modules, entornos, DerivedData… Deja fuera lo que se usó en los últimos \(days) días.")
    case "hidden_downloads": String(localized: "Modelos y descargas de 1 GiB o más en carpetas ocultas, sin uso en \(days) días.")
    case "everything": String(localized: "Todo lo que puede ir a la Papelera, también lo que usa el próximo build.")
    default: ""
    }
}

private func regenTitle(_ value: String) -> String {
    switch value {
    case "yes": String(localized: "Se regenera")
    case "depends": String(localized: "Depende")
    case "partial": String(localized: "Parcial")
    default: String(localized: "No se regenera")
    }
}

// MARK: Acumulados

struct AccumulationsSheet: View {
    @Environment(\.creatorPalette) private var palette
    @Environment(\.closeSheet) private var dismiss
    @Bindable var model: Model
    var showNotices = false
    @State private var group = ""
    /// U2: a group from plan.selections; the table shows only its findings. Exclusive with `group`.
    @State private var selection = ""
    /// The folders marked by hand (AccumulationPick): a group marks its own, the person unmarks what they still use
    /// or marks others in any view of the table. Only these go to the review.
    @State var marked: Set<String> = []
    /// The table's own selection, to mark or unmark several rows at once from the context menu.
    @State private var highlighted: Set<String> = []

    var body: some View {
        Group {
            if let progress = model.accumulationTrashProgress {
                compact { AccumulationTrashProgressView(progress: progress) }
            } else if model.accumulationPendingReceipt != nil {
                compact {
                    Text("Recibo pendiente").font(.headline)
                    HStack {
                        Button("Cerrar") { dismiss() }.keyboardShortcut(.cancelAction)
                        Spacer()
                        Button("Reintentar guardar el recibo") { model.retryAccumulationReceipt() }
                            .keyboardShortcut(.defaultAction).disabled(model.busy)
                    }
                }
            } else if let receipt = model.accumulationReceipt {
                compact {
                    AccumulationReceiptView(receipt: receipt) {
                        dismiss()
                        model.accumulationReceipt = nil
                    }
                }
            } else {
                browse.windowNotices(model, visible: showNotices)
            }
        }
        .presentationSizing(.fitted)
        .interactiveDismissDisabled(model.accumulationTrashProgress != nil)
        .task { await model.loadAccumulations() }
        .onChange(of: model.accumulations) { _, data in
            marked = AccumulationPick.kept(marked, findings: data?["findings"].array ?? [])
            highlighted.formIntersection((data?["findings"].array ?? []).map(\.["id"].string))
        }
    }

    private func compact<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12, content: content)
            .padding(20)
            .windowNotices(model, visible: showNotices)
            .frame(idealWidth: 500, maxWidth: 500)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var browse: some View {
        VStack(alignment: .leading, spacing: 12) {
            PageHeader(title: "Acumulados", subtitle: "Builds, dependencias, cachés y respaldos que crecen solos. Escanear sólo lee; un grupo va a la Papelera sólo después de revisarlo.")
            let data = model.accumulations
            if let release = model.accumulationRelease {
                AccumulationReleaseReview(model: model, plan: release)
            } else if let data {
                volumes(data["volumes"].array)
                if data["state"].string == "none" {
                    Nu9veEmptyState("Se leen sólo nombres, tamaños y fechas de tus carpetas de código y de las cachés conocidas. Sólo se abre el .git/config de cada repo, para su remoto.",
                                    systemImage: "shippingbox")
                } else {
                    summary(data)
                    HStack(alignment: .top, spacing: 12) {
                        VStack(alignment: .leading, spacing: 12) {
                            selections(data["plan"])
                            plan(data["plan"]["groups"].array)
                        }.frame(minWidth: 280, maxWidth: 360)
                        let picked = Set(AccumulationPick.groupIDs(data["plan"], group: selection))
                        let all = data["findings"].array
                        VStack(alignment: .leading, spacing: 8) {
                            let shown = Array(all.filter { (group.isEmpty || $0["rule"].string == group) && (selection.isEmpty || picked.contains($0["id"].string)) }.prefix(500))
                            findings(shown)
                            markBar(shown: shown, all: all, plan: data["plan"])
                        }
                    }
                    libraries(data["libraries"].array)
                }
            } else {
                ProgressView().frame(maxWidth: .infinity)
            }
            HStack {
                if model.analysisRunning { ProgressView().controlSize(.small); Text("Analizando…").font(.caption) }
                Menu("Carpetas") {
                    Button("Elegir carpeta de código…") {
                        pickURL(message: String(localized: "Elige una carpeta donde guardas código")) { url in
                            let current = model.accumulations?["settings"]["roots"].array.map(\.string) ?? []
                            model.accumulationRoots(Array(Set(current + [url.path])).sorted())
                        }
                    }
                    Button("Volver a las de siempre (~/code…)") { model.accumulationRoots(nil) }
                }.fixedSize()
                analysisMenu(model.accumulations)
                Spacer()
                Button("Cerrar") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Analizar", systemImage: "arrow.clockwise") { model.analyze() }
                    .buttonStyle(Nu9veButtonStyle(prominent: true)).disabled(model.analysisRunning)
                    .help("Busca acumulados y vuelve a medir el disco que tienes abierto en Discos. Sólo lee.")
            }
        }
        .padding(20)
        .frame(minWidth: 720, idealWidth: 1040, minHeight: 520, idealHeight: 680)
    }
    private func volumes(_ list: [JSONValue]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(list, id: \.["mount"].string) { volume in
                HStack {
                    Image(systemName: volume["internal"].bool ? "internaldrive" : "externaldrive")
                    Text(volume["label"].string).fontWeight(.medium)
                    Text(String(localized: "\(bytesLabel(volume["free_bytes"].double)) libres de \(bytesLabel(volume["total_bytes"].double))")).font(.caption).monospacedDigit()
                    if volume["accumulated"]["bytes"].double > 0 {
                        Text(String(localized: "· \(bytesLabel(volume["accumulated"]["bytes"].double)) acumulados")).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if volume["almost_full"].bool {
                        Label("Casi lleno", systemImage: "exclamationmark.triangle.fill").foregroundStyle(palette.warning).font(.caption)
                            .help(String(localized: "Quedan menos de \(bytesLabel(volume["min_free_bytes"].double)) libres"))
                    }
                }
            }
            if let internalVolume = list.first(where: { $0["internal"].bool }) {
                HStack {
                    Text("Avisar en esta Mac con menos de").font(.caption).foregroundStyle(.secondary)
                    Picker("", selection: Binding(get: { internalVolume["min_free_bytes"].double },
                                                  set: { model.accumulationThreshold($0) })) {
                        ForEach([5.0, 10, 20, 50, 100], id: \.self) { gib in Text("\(Int(gib)) GiB").tag(gib * 1_073_741_824) }
                    }.labelsHidden().fixedSize()
                }
            }
        }.modifier(Panel())
    }
    private func summary(_ data: JSONValue) -> some View {
        let history = data["history"].array
        // Comparing with a scan of other kinds would read as growth or savings that are not there.
        let previous = history.dropLast().last.flatMap { $0["kinds"] == data["kinds"] ? $0["summary"]["bytes"].double : nil }
        let now = data["summary"]["bytes"].double
        return HStack {
            Text(String(localized: "\(bytesLabel(now)) en \(Int(data["summary"]["findings"].double)) hallazgos")).font(.headline)
            if let previous { Text(String(localized: "(\(now >= previous ? "+" : "−")\(bytesLabel(abs(now - previous))) desde el escaneo anterior)")).font(.caption).foregroundStyle(.secondary) }
            Spacer()
            Text(String(localized: "Escaneado \(ago(data["scanned_at"].string))")).font(.caption).foregroundStyle(.secondary)
            if !data["kinds"].array.isEmpty {
                Label(String(localized: "Análisis parcial: \(data["kinds"].array.map { kindTitle($0.string) }.joined(separator: ", "))"), systemImage: "line.3.horizontal.decrease.circle")
                    .font(.caption).lineLimit(1).help("Este escaneo sólo buscó esos tipos. En «Análisis», elige «Todo» para el resto.")
            }
            if data["truncated"].bool { Label("Incompleto", systemImage: "exclamationmark.circle").font(.caption).help("Se alcanzó el tope de entradas; elige carpetas más pequeñas.") }
        }
    }
    /// U2: pick a whole group at once. Only a list to review: sending it to the Trash is phase 2.
    private func selections(_ plan: JSONValue) -> some View {
        let days = Int(plan["in_use_days"].double)
        return VStack(alignment: .leading, spacing: 6) {
            Text("Por grupo").font(.headline)
            Text("Un grupo marca sus carpetas. En la tabla desmarca lo que sigas usando o marca otras; sólo lo marcado pasa a la revisión.").font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            ForEach(plan["selections"].array, id: \.["id"].string) { item in
                let id = item["id"].string
                Button {
                    selection = selection == id ? "" : id; group = ""
                    // Choosing a group marks exactly its folders; choosing it again only shows every finding.
                    if selection == id { marked = Set(AccumulationPick.groupIDs(plan, group: id)) }
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Text(selectionTitle(id)).fontWeight(selection == id ? .semibold : .regular).fixedSize(horizontal: false, vertical: true)
                            Spacer()
                            Text(bytesLabel(item["bytes"].double)).monospacedDigit()
                        }
                        Text(selectionNote(id, days: days)).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        HStack(spacing: 8) {
                            Text(String(localized: "Hallazgos: \(Int(item["findings"].double))"))
                            if item["held_in_use"]["findings"].double > 0 {
                                Text(String(localized: "· quedan fuera \(Int(item["held_in_use"]["findings"].double)) en uso (\(bytesLabel(item["held_in_use"]["bytes"].double)))"))
                            }
                            if item["confirmations"].double >= 2 {
                                Image(systemName: "exclamationmark.shield").foregroundStyle(palette.warning).help("Incluye respaldos que no se regeneran: pedirán dos confirmaciones")
                            }
                        }.font(.caption2).foregroundStyle(.secondary)
                    }.contentShape(Rectangle())
                }
                .buttonStyle(.plain).disabled(item["findings"].double == 0)
            }
            if let last = model.accumulations?["releases"].array.first {
                Text(String(localized: "Última vez: \(Int(last["moved"].double)) carpetas, \(bytesLabel(last["moved_bytes"].double)), \(ago(last["released_at"].string))"))
                    .font(.caption2).foregroundStyle(.secondary)
            }
        }.modifier(Panel())
    }
    /// U2: what the next scan looks for; by default, every kind.
    private func analysisMenu(_ data: JSONValue?) -> some View {
        let kinds = data?["analysis_kinds"].array.map { $0["kind"].string } ?? []
        // null (or nothing yet) is every kind.
        let saved = data?["settings"]["kinds"].array.map(\.string) ?? []
        let chosen: [String]? = saved.isEmpty ? nil : saved
        return Menu(chosen == nil ? String(localized: "Análisis: todo") : String(localized: "Análisis: \(chosen!.count) de \(kinds.count) tipos")) {
            Button("Todo") { model.accumulationKinds(nil) }
            Divider()
            ForEach(kinds, id: \.self) { kind in
                let on = chosen?.contains(kind) ?? true
                Toggle(kindTitle(kind), isOn: Binding(get: { on }, set: { value in
                    var next = chosen ?? kinds
                    if value { next.append(kind) } else { next.removeAll { $0 == kind } }
                    let ordered = kinds.filter(next.contains)
                    // Every kind is the default; none is not an analysis.
                    guard !ordered.isEmpty else { return }
                    model.accumulationKinds(ordered.count == kinds.count ? nil : ordered)
                }))
            }
        }
        .fixedSize().disabled(kinds.isEmpty || model.accumulationsRunning)
        .help("Qué tipos busca el próximo escaneo. Por omisión, todos.")
    }
    private func plan(_ groups: [JSONValue]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Plan por tipo").font(.headline)
            Text("Nada se borra en definitiva desde aquí. Un grupo revisado va a la Papelera; lo que no se regenera pide dos confirmaciones.").font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    Button { group = ""; selection = "" } label: { Text("Todos").fontWeight(group.isEmpty && selection.isEmpty ? .semibold : .regular) }.buttonStyle(.plain)
                    ForEach(groups, id: \.["rule"].string) { g in
                        Button { group = g["rule"].string; selection = "" } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                HStack {
                                    Text(g["label"].string).fontWeight(group == g["rule"].string ? .semibold : .regular)
                                    Spacer()
                                    Text(bytesLabel(g["bytes"].double)).monospacedDigit()
                                }
                                HStack(spacing: 6) {
                                    Text(regenTitle(g["regenerates"].string))
                                    Text("· " + g["cost_note"].string).lineLimit(2)
                                }.font(.caption).foregroundStyle(.secondary)
                                if g["action"].string == "manual" {
                                    Label("Se libera desde su herramienta, no a la Papelera", systemImage: "wrench.and.screwdriver").font(.caption2).foregroundStyle(.secondary)
                                } else if g["confirmations"].double >= 2 {
                                    Label("Pide dos confirmaciones", systemImage: "exclamationmark.shield").font(.caption2).foregroundStyle(palette.warning)
                                }
                            }.contentShape(Rectangle())
                        }.buttonStyle(.plain)
                        Divider()
                    }
                }
            }
        }.modifier(Panel())
    }
    private func findings(_ rows: [JSONValue]) -> some View {
        let list = rows.map(AccumulationRow.init)
        return Table(list, selection: $highlighted) {
            TableColumn("") { row in
                Toggle("", isOn: Binding(get: { marked.contains(row.id) },
                                         set: { on in if on { marked.insert(row.id) } else { marked.remove(row.id) } }))
                    .toggleStyle(.checkbox).labelsHidden().disabled(!row.markable)
                    .help(row.markable ? String(localized: "Marcar para revisar") : String(localized: "Se libera desde su herramienta, no a la Papelera"))
            }.width(22)
            TableColumn("Ruta") { row in
                Text((row.path as NSString).abbreviatingWithTildeInPath).lineLimit(1).truncationMode(.head).help(row.path)
            }.width(min: 130, ideal: 190)
            TableColumn("Tipo") { row in Text(row.label).lineLimit(1).help(row.label) }.width(min: 100, ideal: 124)
            TableColumn("Tamaño") { Text(bytesLabel($0.bytes)).monospacedDigit() }.width(min: 56, ideal: 64)
            TableColumn("Último uso") { Text(ago($0.lastUsed)).lineLimit(1) }.width(min: 92, ideal: 104)
            TableColumn("Actividad") { row in
                Text(row.activity.isEmpty ? "—" : ago(row.activity)).foregroundStyle(.secondary)
                    .help("Último commit o checkout del repo, o la última conversación de agentes del proyecto")
            }.width(min: 70, ideal: 100)
            TableColumn("Dueño") { row in
                HStack(spacing: 4) {
                    ProjectIcon(path: row.icon)
                    Text(row.owner).lineLimit(1).foregroundStyle(.secondary)
                }.help(row.remote.isEmpty ? row.owner : row.owner + " · " + row.remote)
            }.width(min: 60, ideal: 120)
            TableColumn("Remoto") { row in
                Text(row.remote.isEmpty ? "—" : row.remote).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary).textSelection(.enabled)
            }.width(min: 70, ideal: 150)
        }
        .contextMenu(forSelectionType: String.self) { ids in
            let markable = list.filter { ids.contains($0.id) && $0.markable }.map(\.id)
            Button(ids.count > 1 ? String(localized: "Marcar las \(ids.count)") : String(localized: "Marcar")) { marked.formUnion(markable) }
                .disabled(markable.allSatisfy(marked.contains))
            Button(ids.count > 1 ? String(localized: "Desmarcar las \(ids.count)") : String(localized: "Desmarcar")) { marked.subtract(ids) }
                .disabled(marked.isDisjoint(with: ids))
            Divider()
            Button("Mostrar en Finder") {
                NSWorkspace.shared.activateFileViewerSelecting(list.filter { ids.contains($0.id) }.map { URL(fileURLWithPath: $0.path) })
            }
        }
        .modifier(CreatorListSurface())
    }
    /// What is marked, across every view of the table, and the review of exactly that.
    private func markBar(shown: [JSONValue], all: [JSONValue], plan: JSONValue) -> some View {
        let picked = all.filter { marked.contains($0["id"].string) }
        let bytes = picked.reduce(0) { $0 + $1["bytes_on_disk"].double }
        let days = Int(plan["in_use_days"].double)
        let inUse = picked.filter { AccumulationPick.inUse($0, days: days) }.count
        let visible = shown.filter(AccumulationPick.markable).map { $0["id"].string }
        let request = AccumulationPick.request(marked: marked, group: selection, plan: plan)
        let status = HStack(spacing: 8) {
            Text(marked.isEmpty ? String(localized: "Nada marcado") : String(localized: "\(picked.count) marcadas · \(bytesLabel(bytes))"))
                .monospacedDigit()
            if inUse > 0 {
                Label(String(localized: "\(inUse) con uso en los últimos \(days) días"), systemImage: "clock.badge.exclamationmark")
                    .font(.caption).foregroundStyle(palette.warning)
                    .help("Las usó un build, su repo o los agentes del proyecto hace poco. Desmárcalas si las sigues usando.")
            }
        }
        let buttons = HStack(spacing: 8) {
            Button("Marcar las visibles") { marked.formUnion(visible) }.disabled(visible.allSatisfy(marked.contains))
            Button("Desmarcar todo") { marked = [] }.disabled(marked.isEmpty)
            Button("Revisar para la Papelera…", systemImage: "trash") {
                if let request { model.planAccumulationRelease(request.selection, ids: request.ids) }
            }
            .buttonStyle(Nu9veButtonStyle(prominent: true))
            .disabled(request == nil || model.busy || model.accumulationsRunning)
            .help("Vuelve a medir cada carpeta marcada y muestra el plan. Todavía no mueve nada.")
        }
        // Beside the buttons if everything fits in a line; otherwise above them, and no button breaks in two.
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) { status; Spacer(minLength: 8); buttons }.lineLimit(1)
            VStack(alignment: .leading, spacing: 8) {
                status
                buttons.lineLimit(1).fixedSize().frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
    }
    private func libraries(_ list: [JSONValue]) -> some View {
        DisclosureGroup("Bibliotecas de los perfiles (datos vivos, nunca acumulados)") {
            ForEach(list, id: \.["profile_id"].string) { profile in
                VStack(alignment: .leading, spacing: 2) {
                    Text(profile["display_name"].string + " · " + profile["profile_id"].string).fontWeight(.medium)
                    ForEach(profile["apps"].array, id: \.["app"].string) { app in
                        Text(app["app"].string + ": " + app["library"].string).font(.caption).textSelection(.enabled)
                            .foregroundStyle(app["present"].bool ? .primary : .secondary)
                    }
                }
            }
            if list.isEmpty { Text("Sin perfiles de la suite en esta Mac.").font(.caption).foregroundStyle(.secondary) }
        }.font(.callout)
    }
}

/// A project's own icon (favicon or app icon) at 14 pt, or nothing.
struct ProjectIcon: View {
    let path: String
    var body: some View {
        if !path.isEmpty, let image = NSImage(contentsOfFile: path) {
            Image(nsImage: image).resizable().interpolation(.high).frame(width: 14, height: 14).clipShape(RoundedRectangle(cornerRadius: 3))
        }
    }
}

struct AccumulationRow: Identifiable {
    let id: String, path: String, label: String, bytes: Double, lastUsed: String, activity: String, owner: String
    /// U2: the repository's remote (without credentials) and the project's own icon, when there are.
    let remote: String, icon: String
    /// Goes to the Trash after a review; `manual` findings are freed from their own tool.
    let markable: Bool
    init(_ value: JSONValue) {
        markable = AccumulationPick.markable(value)
        remote = value["repo_remote"].string; icon = value["project_icon"].string
        id = value["id"].string; path = value["path"].string; label = value["label"].string
        bytes = value["bytes_on_disk"].double; lastUsed = value["last_used_at"].string
        activity = [value["repo_activity_at"].string, value["agent_activity_at"].string].max() ?? ""
        let repo = value["repo"].string
        owner = !value["owner_app"].string.isEmpty ? value["owner_app"].string
            : repo.isEmpty ? "" : URL(fileURLWithPath: repo).lastPathComponent
    }
}

// MARK: Perfiles en esta Mac

struct SuiteProfilesSection: View {
    @Environment(\.creatorPalette) private var palette
    @Bindable var model: Model
    @State private var confirming = false
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Perfiles en esta Mac", systemImage: "person.2.crop.square.stack").font(.headline)
            Text("Los perfiles que la suite conoce en esta computadora y en qué apps tienen biblioteca. Lo que no es de nüün sólo se muestra.")
                .font(.caption).foregroundStyle(.secondary)
            let data = model.suiteProfiles
            switch data?["file"]["state"].string ?? "" {
            case "invalid":
                Label("El archivo de perfiles no es válido (\(data?["file"]["problem"].string ?? "")); nüün no lo modifica.", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(palette.warning).font(.caption)
            case "missing":
                Text("Aún no hay archivo de perfiles en esta Mac.").font(.caption)
            case "unavailable":
                Text("Sin archivo de perfiles en esta raíz de pruebas.").font(.caption)
            default: EmptyView()
            }
            ForEach(data?["profiles"].array ?? [], id: \.["profile_id"].string) { profile in
                VStack(alignment: .leading, spacing: 3) {
                    HStack {
                        Text(profile["display_name"].string).fontWeight(.medium)
                        Text(profile["profile_id"].string).foregroundStyle(.secondary)
                        if !profile["aliases"].array.isEmpty { Text("(" + profile["aliases"].array.map(\.string).joined(separator: ", ") + ")").font(.caption).foregroundStyle(.secondary) }
                        Spacer()
                        Text(kind(profile["kind"].string)).font(.caption).foregroundStyle(.secondary)
                    }
                    ForEach(profile["apps"].array, id: \.["app"].string) { app in
                        HStack(spacing: 6) {
                            Image(systemName: app["own"].bool ? "checkmark.circle.fill" : "lock").foregroundStyle(app["own"].bool ? palette.success : palette.muted)
                            Text(app["app"].string).frame(width: 50, alignment: .leading)
                            Text(app["library"].string).lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                                .foregroundStyle(app["library_present"].bool ? .primary : .secondary)
                            if app["default"].bool { Text("predeterminado").font(.caption2).foregroundStyle(.secondary) }
                        }.font(.caption)
                    }
                    if profile["apps"].array.isEmpty { Text("Sin biblioteca en ninguna app").font(.caption).foregroundStyle(.secondary) }
                }
                Divider()
            }
            let pending = (data?["nuun"].array ?? []).filter { !$0["registered"].bool && $0["suite_id_ok"].bool }
            if !pending.isEmpty, data?["file"]["state"].string != "invalid", data?["file"]["state"].string != "unavailable" {
                HStack {
                    Text("Sin registrar: " + pending.map(\.["id"].string).joined(separator: ", ")).font(.caption)
                    Spacer()
                    Button("Registrar en esta Mac…") { confirming = true }.disabled(model.busy)
                }
            }
        }
        .task { await model.loadSuiteProfiles() }
        .confirmationDialog("¿Agregar los perfiles de nüün al archivo de perfiles de esta Mac?", isPresented: $confirming) {
            Button("Registrar") { model.registerSuiteProfiles() }
        } message: {
            Text("nüün agrega su entrada en cada perfil (y crea los que no existan). No cambia lo que otras apps guardan ni mueve bibliotecas.")
        }
    }
    private func kind(_ value: String) -> String {
        switch value {
        case "team": String(localized: "Equipo")
        case "viewer": String(localized: "Ver como")
        default: String(localized: "Persona")
        }
    }
}
