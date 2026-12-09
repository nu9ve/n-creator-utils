import SwiftUI
import NuunCore

/// R3 (2026-12-08): the catalog snapshots on a backup disk (`catalog_snapshots`), and restoring one whole snapshot
/// (`catalog_snapshot_restore`) after an explicit confirmation. The engine verifies it and sets the current catalog
/// aside first; this view only lists, asks and reports.
struct CatalogSnapshotsSettings: View {
    @Environment(\.creatorPalette) private var palette
    @Bindable var model: Model
    @State private var archive = ""
    @State private var listing: JSONValue = .null
    @State private var pending: JSONValue? = nil
    @State private var loading = false

    private var archives: [JSONValue] { model.volumes.filter { $0["role"].string == "archive" } }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Respaldos del catálogo", systemImage: "clock.arrow.circlepath").font(palette.heading(.title3))
            Text("Copias completas del catálogo (proyectos, etiquetas, decisiones y journals) en el disco de respaldo. Se guardan las últimas \(number(listing["policy"]["keep_last"], 10)), una por día durante \(number(listing["policy"]["daily_days"], 30)) días y una por semana durante \(number(listing["policy"]["weekly_weeks"], 52)) semanas.")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                SkinSelect(title: "Disco de respaldo", selection: $archive,
                           options: archives.map { ($0["name"].string, $0["name"].string + ($0["online"].bool ? "" : String(localized: " (ausente)"))) })
                Button("Actualizar") { load() }.disabled(archive.isEmpty || loading || model.busy)
            }
            let snapshots = listing["snapshots"].array
            if loading { ProgressView().controlSize(.small) }
            else if archive.isEmpty { Text("Registra un disco de respaldo para ver sus copias del catálogo.").font(.caption) }
            else if snapshots.isEmpty { Text("Este disco aún no tiene copias del catálogo.").font(.caption) }
            ForEach(Array(snapshots.enumerated()), id: \.offset) { _, snapshot in
                HStack {
                    Image(systemName: "cylinder.split.1x2")
                    VStack(alignment: .leading) {
                        Text(snapshot["created_at"].string).fontWeight(snapshot["last"].bool ? .semibold : .regular)
                        Text(URL(fileURLWithPath: snapshot["path"].string).lastPathComponent + (snapshot["size"].double > 0 ? " · " + ByteCountFormatter.string(fromByteCount: Int64(snapshot["size"].double), countStyle: .file) : ""))
                            .font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                    }
                    Spacer()
                    if snapshot["last"].bool { Text("Más reciente").font(.caption).foregroundStyle(.secondary) }
                    Button("Verificar") { verify(snapshot) }
                    Button("Restaurar…") { pending = snapshot }
                }.disabled(model.busy)
                Divider()
            }
        }
        .onAppear {
            if archive.isEmpty { archive = archives.first(where: { $0["online"].bool })?["name"].string ?? archives.first?["name"].string ?? "" }
            load()
        }
        .alert("¿Restaurar el catálogo de \(pending?["created_at"].string ?? "")?", isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } })) {
            Button("Restaurar", role: .destructive) { if let snapshot = pending { restore(snapshot) }; pending = nil }
            Button("Cancelar", role: .cancel) { pending = nil }
        } message: {
            Text("Todo el catálogo vuelve a ese momento: proyectos, etiquetas, jobs y ajustes posteriores dejan de verse. El catálogo actual no se borra: se aparta en la carpeta de estado antes de restaurar.")
        }
    }

    func number(_ value: JSONValue, _ fallback: Int) -> Int { value.double > 0 ? Int(value.double) : fallback }

    func load() {
        guard !archive.isEmpty, let client = model.client else { return }
        loading = true
        Task {
            defer { loading = false }
            do { listing = try await client.call("catalog_snapshots", ["archive": .string(archive)]) }
            catch { listing = .null; model.error = error.localizedDescription }
        }
    }

    func verify(_ snapshot: JSONValue) {
        let params: [String: JSONValue] = ["archive": .string(archive), "path": snapshot["path"]]
        model.operation(String(localized: "Verificando la copia del catálogo"), scope: .settings) {
            _ = try await model.client!.call("catalog_snapshot_verify", params)
            model.message = String(localized: "Copia verificada: SHA-256 e integridad de SQLite correctos")
        }
    }

    func restore(_ snapshot: JSONValue) {
        let params: [String: JSONValue] = ["archive": .string(archive), "path": snapshot["path"], "confirm": .bool(true)]
        model.operation(String(localized: "Restaurando el catálogo"), scope: .settings) {
            let result = try await model.client!.call("catalog_snapshot_restore", params)
            model.message = String(localized: "Catálogo restaurado; el anterior quedó en ") + result["set_aside"].string
            await model.refresh()
            load()
        }
    }
}
