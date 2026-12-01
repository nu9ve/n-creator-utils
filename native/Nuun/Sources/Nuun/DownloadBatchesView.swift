import AppKit
import SwiftUI
import NuunCore

struct DownloadBatchesView: View {
    @Bindable var model: Model
    @AppStorage("nuun.dj.work.id") private var work = ""
    @AppStorage("nuun.dj.work.folder") private var workFolder = "mix"
    @AppStorage("nuun.dj.archive.id") private var archive = ""
    @AppStorage("nuun.dj.archive.folder") private var archiveFolder = "musica/tandas"
    @State private var batches: [JSONValue] = []
    @State private var history: [JSONValue] = []
    @State private var review: JSONValue?
    @State private var archiveReview: JSONValue?
    @State private var archiveBatch: JSONValue?
    @State private var busy = false
    @State private var status = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                SectionTitle("Tandas en Descargas")
                Spacer()
                Button("Actualizar", systemImage: "arrow.clockwise") { Task { await refresh() } }.disabled(busy)
            }
            DisclosureGroup("Destinos de música") {
                Picker("Disco de trabajo", selection: $work) {
                    Text("Elegir disco").tag("")
                    ForEach(model.volumes.filter { $0["role"].string == "work" }, id: \.["id"].string) { disk in
                        Text(diskLabel(disk)).tag(disk["id"].string)
                    }
                }.onChange(of: work) { review = nil }
                TextField("Carpeta de trabajo", text: $workFolder).textFieldStyle(.roundedBorder)
                    .onChange(of: workFolder) { review = nil }
                Picker("Respaldo activo", selection: $archive) {
                    Text("Elegir disco").tag("")
                    ForEach(model.volumes.filter { $0["role"].string == "archive" }, id: \.["id"].string) { disk in
                        Text(diskLabel(disk)).tag(disk["id"].string)
                    }
                }.onChange(of: archive) { archiveReview = nil }
                TextField("Carpeta en respaldo", text: $archiveFolder).textFieldStyle(.roundedBorder)
                    .onChange(of: archiveFolder) { archiveReview = nil }
                HStack {
                    Button("Añadir SSD para editar…") { model.registerVolume(role: "work") }
                    Button("Añadir disco de respaldo…") { model.registerVolume(role: "archive") }
                }
            }.disabled(busy || model.busy)
            if !batches.isEmpty && !online(work) {
                Text(work.isEmpty ? "Elige un SSD en Destinos de música." : "Conecta el SSD de música para revisar la tanda.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            if let review {
                transferReview(review)
            } else {
                ForEach(batches, id: \.["name"].string) { batch in
                    HStack {
                        Label(batch["name"].string, systemImage: "music.note.list")
                        Text("\(Int(batch["tracks"].double)) pistas").foregroundStyle(.secondary)
                        Spacer()
                        Button("Revisar…") { plan(batch["name"].string) }
                            .disabled(busy || !online(work))
                    }
                }
            }
            if let archiveReview, let archiveBatch {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Respaldar \(archiveBatch["batch"].string)").font(.headline)
                    Text("\(Int(archiveReview["new"].array.count + archiveReview["changed"].array.count)) archivos por verificar")
                    Text(archiveReview["folder"].string).font(.caption).foregroundStyle(.secondary)
                    HStack {
                        Button("Cancelar") { self.archiveReview = nil }
                        Button("Respaldar", systemImage: "externaldrive") { applyArchive(archiveReview, batch: archiveBatch) }
                            .buttonStyle(CreatorButtonStyle(prominent: true))
                    }.disabled(busy)
                }.modifier(Panel())
            } else {
                ForEach(history, id: \.["id"].string) { batch in
                    HStack {
                        Label(batch["batch"].string, systemImage: batch["archived"].bool ? "checkmark.circle" : "externaldrive")
                        Spacer()
                        if batch["state"].string != "completed" {
                            Button("Ver revisión") { review = batch }.disabled(busy)
                        } else if batch["archived"].bool {
                            Text("Respaldada").foregroundStyle(.secondary)
                        } else {
                            Button("Revisar respaldo…") { planArchive(batch) }.disabled(busy || !online(archive))
                        }
                    }
                }
            }
            if busy { ProgressView().controlSize(.small).accessibilityLabel("Procesando tanda") }
            if !status.isEmpty { Text(status).font(.callout).foregroundStyle(.secondary).textSelection(.enabled) }
        }.modifier(Panel())
            .task { await refresh() }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                if !busy { Task { await refresh() } }
            }
    }

    private func diskLabel(_ disk: JSONValue) -> String {
        disk["online"].bool ? disk["name"].string : String(localized: "\(disk["name"].string) · desconectado")
    }

    private func online(_ id: String) -> Bool {
        model.volumes.contains { $0["id"].string == id && $0["online"].bool }
    }

    private func transferReview(_ plan: JSONValue) -> some View {
        let count = plan["files"].array.count
        let present = Int(plan["existing"].double)
        return VStack(alignment: .leading, spacing: 6) {
            Text(plan["batch"].string).font(.headline)
            Text(plan["destination"].string).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
            Text("\(present) ya presentes · \(count - present) por copiar")
            Text("Después de verificar el SSD, las pistas revisadas de Descargas irán a la Papelera.")
                .font(.callout).foregroundStyle(.secondary)
            DisclosureGroup("Revisar pistas") {
                ForEach(plan["files"].array, id: \.["source"].string) { file in
                    let original = URL(fileURLWithPath: file["source"].string).lastPathComponent
                    let destination = URL(fileURLWithPath: file["target"].string).lastPathComponent
                    Text(original == destination ? original : "\(original) → \(destination)").font(.caption)
                }
            }
            HStack {
                Button("Cerrar") { review = nil }
                Button("Copiar al SSD y liberar Descargas", systemImage: "checkmark.shield") { apply(plan) }
                    .buttonStyle(CreatorButtonStyle(prominent: true))
                    .disabled(busy || !online(plan["work"].string))
            }.disabled(busy)
        }.modifier(Panel())
    }

    private func refresh() async {
        guard let client = model.client else { return }
        do {
            batches = try await client.call("download_batches").array
            history = try await client.call("download_batch_history").array
        } catch { status = error.localizedDescription }
    }

    private func plan(_ batch: String) {
        run { client in
            review = try await client.call("download_batch_plan", ["batch": .string(batch), "work": .string(work),
                                                                  "folder": .string(workFolder)])
        }
    }

    private func apply(_ plan: JSONValue) {
        run { client in
            _ = try await client.call("download_batch_apply", ["plan_id": plan["id"], "digest": plan["digest"]])
            review = nil
            await refresh()
            status = String(localized: "Tanda verificada en el SSD. Las pistas locales están en la Papelera.")
        }
    }

    private func planArchive(_ batch: JSONValue) {
        run { client in
            archiveReview = try await client.call("download_batch_archive_plan", ["id": batch["id"], "archive": .string(archive),
                                                                                  "folder": .string(archiveFolder)])
            archiveBatch = batch
        }
    }

    private func applyArchive(_ plan: JSONValue, batch: JSONValue) {
        run { client in
            _ = try await client.call("download_batch_archive_apply", ["id": batch["id"], "plan_id": plan["id"],
                                                                       "digest": plan["digest"]])
            archiveReview = nil
            archiveBatch = nil
            await refresh()
        }
    }

    private func run(_ perform: @escaping @MainActor (BackendClient) async throws -> Void) {
        guard !busy, let client = model.client else { return }
        busy = true
        status = ""
        Task {
            defer { busy = false }
            do { try await perform(client) }
            catch { status = error.localizedDescription }
        }
    }
}
