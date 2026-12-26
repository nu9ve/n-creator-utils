import NuMacShell
import SwiftUI
import Nu9veAccount
import NuunCore

/// Ajustes › Cuenta, below the machines: the key of the person's files, the devices waiting for it and the notes that
/// arrive from other devices (notas entre dispositivos §7.4, agent `cloud_v1` 0.12). The words are shown numbered,
/// with their accents, and said not to be a password (nu9ve-words-v1 §3).
struct AccountSpaceSettings: View {
    @Environment(\.creatorPalette) private var palette
    @Bindable var store: SuiteAccountStore
    /// Two tabs of the page: the key with the devices waiting for it, or the notes that arrive.
    let showsNotes: Bool
    @State private var recovering = false
    @State private var typed = ""
    @State private var rejecting: PendingDevice?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !store.spaceSupported {
                Nu9veBanner(.info, message: String(localized: "El agente de esta Mac todavía no trae la llave de tus archivos ni las notas de otros dispositivos (hace falta la versión 0.12)."))
            } else if let space = store.space {
                if showsNotes {
                    if let sync = store.sync { feeds(sync) }
                } else {
                    if space.here == .ready { pending(space) }
                    key(space)
                }
            }
        }
        .confirmationDialog(rejecting.map { String(localized: "¿Rechazar «\($0.name)»?") } ?? "",
                            isPresented: Binding(get: { rejecting != nil }, set: { if !$0 { rejecting = nil } }),
                            titleVisibility: .visible, presenting: rejecting) { device in
            Button("Rechazar", role: .destructive) { Task { await store.reject(device) } }
            Button("Cancelar", role: .cancel) {}
        } message: { _ in
            Text("No recibe la llave de tus archivos. Si no reconoces ese dispositivo, revócalo también en «Máquinas de la cuenta».")
        }
    }

    // MARK: the key

    @ViewBuilder private func key(_ space: SpaceState) -> some View {
        Nu9veSectionHeader("Llave de tus archivos")
        if let creation = store.creation {
            created(creation)
        } else {
            switch space.here {
            case .noSpace:
                Text("Tus notas viajan cifradas entre tus dispositivos con una llave que sólo ellos tienen. Esta cuenta todavía no la tiene.")
                    .foregroundStyle(.secondary)
                HStack {
                    Button("Crear la llave") { Task { await store.createSpace() } }
                    Button("Recuperar con tus 24 palabras") { recovering = true }
                }
            case .needsApproval:
                Nu9veBanner(.warning, message: String(localized: "Esta Mac espera a otra: abre nüün en una Mac que ya tenga la llave, en Ajustes › Cuenta, y aprueba esta desde ahí comparando las seis palabras."))
                Button("Recuperar con tus 24 palabras") { recovering = true }
            case .ready:
                Label(space.epoch.map { String(localized: "Esta Mac tiene la llave (época \($0)).") } ?? String(localized: "Esta Mac tiene la llave."),
                      systemImage: "key.fill")
                    .foregroundStyle(palette.success)
                if !space.holders.isEmpty {
                    Text(verbatim: String(localized: "La tienen: \(space.holders.map(\.name).joined(separator: ", "))."))
                        .font(.caption).foregroundStyle(.secondary)
                }
                if !space.recovery {
                    Text("Esta cuenta no tiene recuperación con 24 palabras.").font(.caption).foregroundStyle(.secondary)
                }
                if space.rotate {
                    Text("Se revocó un dispositivo: el agente hará una llave nueva para los demás.").font(.caption).foregroundStyle(.secondary)
                }
            }
            if recovering && space.here != .ready { recovery }
        }
    }

    private func created(_ creation: SpaceCreation) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Escribe estas 24 palabras en papel, en orden, y guárdalas donde no se pierdan. No son una contraseña: sirven para recuperar tus archivos en una Mac nueva.")
            words(creation.words, columns: 4)
            Nu9veBanner(.danger, message: String(localized: "Si pierdes todas tus Macs y estas palabras, nadie puede abrir tus archivos: tampoco nu9ve. Sólo se muestran ahora."))
            HStack {
                Button("Ya las guardé") { Task { await store.confirmCreation() } }.keyboardShortcut(.defaultAction)
                Button("Cancelar") { store.cancelCreation() }
            }
        }
    }

    private var recovery: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Escribe tus 24 palabras en orden, separadas por espacios.").font(.caption).foregroundStyle(.secondary)
            TextEditor(text: $typed).font(.body.monospaced()).frame(height: 72)
                .overlay(palette.control.stroke(palette.muted.opacity(0.4)))
            HStack {
                Text(verbatim: String(localized: "\(SuiteAccountStore.words(in: typed).count) de 24")).font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Cancelar") { recovering = false; typed = "" }
                Button("Recuperar") {
                    Task {
                        if await store.recover(words: typed) { recovering = false; typed = "" }
                    }
                }.disabled(SuiteAccountStore.words(in: typed).count != 24)
            }
        }
    }

    // MARK: devices waiting

    @ViewBuilder private func pending(_ space: SpaceState) -> some View {
        if !space.pending.isEmpty {
            Nu9veSectionHeader("Dispositivos nuevos", count: space.pending.count)
            ForEach(space.pending) { device in
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        Image(systemName: device.platform == "ios" ? "iphone" : "laptopcomputer").foregroundStyle(palette.muted)
                        Text(verbatim: device.name).fontWeight(.medium)
                        Text(verbatim: [device.platform, Self.when(device.createdAt)].compactMap { $0 }.joined(separator: " · "))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Text("Compara estas seis palabras con las que muestra ese dispositivo. No son una contraseña.")
                        .font(.caption).foregroundStyle(.secondary)
                    words(device.words, columns: 6)
                    HStack {
                        Button("Aprobar") { Task { await store.approve(device) } }
                        Button("Rechazar…") { rejecting = device }
                    }
                }.padding(.vertical, 4)
                Divider()
            }
        }
    }

    // MARK: notes of other devices

    private func feeds(_ sync: SyncState) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Nu9veSectionHeader("Notas de otros dispositivos", count: sync.feeds.count, loading: store.busy) {
                Button("Buscar ahora") { Task { await store.syncNow() } }.disabled(!sync.enabled)
            }
            Toggle("Traer a esta Mac las notas de mis otros dispositivos",
                   isOn: Binding(get: { sync.enabled }, set: { on in Task { await store.setSync(enabled: on) } }))
            if let last = Self.when(sync.lastPollAt) {
                Text(verbatim: String(localized: "Última búsqueda \(last).")).font(.caption).foregroundStyle(.secondary)
            }
            if sync.feeds.isEmpty {
                Nu9veEmptyState("Todavía no llegan notas de otros dispositivos.", systemImage: "iphone.and.arrow.forward", compact: true)
            }
            ForEach(sync.feeds) { feed in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: feed.device.platform == "ios" ? "iphone" : "laptopcomputer")
                        .foregroundStyle(feed.state == .ok ? palette.success : palette.muted)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: "\(feed.device.name) · \(feed.app)").fontWeight(.medium)
                        Text(verbatim: details(feed)).font(.caption).foregroundStyle(.secondary)
                        if let message = feed.message { Text(verbatim: message).font(.caption).foregroundStyle(palette.danger) }
                    }
                    Spacer()
                    if !feed.device.active || feed.state == .conflict || feed.state == .paused {
                        Button("Quitar de esta Mac") { Task { await store.forget(feed) } }
                    }
                }.padding(.vertical, 2)
            }
        }
    }

    private func details(_ feed: SyncFeed) -> String {
        let state: String? = switch feed.state {
        case .ok: nil
        case .gap: String(localized: "falta algo, vuelve a intentar")
        case .conflict: String(localized: "en conflicto")
        case .paused: String(localized: "en pausa: dispositivo revocado")
        case .error: String(localized: "con error")
        }
        let last = Self.when(feed.lastChangeAt).map { String(localized: "última \($0)") }
        return [String(localized: "\(feed.items) notas"), last, state].compactMap { $0 }.joined(separator: " · ")
    }

    // MARK: words

    /// Numbered, in order, with their accents; selectable so the person can compare them, never copied for them.
    private func words(_ list: [String], columns: Int) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), alignment: .leading), count: columns), alignment: .leading, spacing: 4) {
            ForEach(Array(list.enumerated()), id: \.offset) { i, word in
                HStack(spacing: 4) {
                    Text(verbatim: "\(i + 1).").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    Text(verbatim: word).font(.body.monospaced())
                }
            }
        }
        .padding(8)
        .background(palette.accentSoft, in: palette.control)
    }

    private static func when(_ iso: String?) -> String? {
        guard let iso, let date = try? Date(iso, strategy: .iso8601) else { return nil }
        return date.formatted(.relative(presentation: .named))
    }
}
