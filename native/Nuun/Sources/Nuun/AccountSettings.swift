import AppKit
import NuMacShell
import SwiftUI
import Nu9veAccount
import NuunCore

/// Ajustes › Cuenta: the suite account through the agent (nu9ve-agent-v1 §5.2). Shown only when the agent announces
/// `cloud_v1`; nüün never holds a token or a key. Logging in opens the system browser; the agent's module does the rest.
struct AccountSettings: View {
    @Environment(\.creatorPalette) private var palette
    @Bindable var store: SuiteAccountStore
    let model: Model
    @State private var renaming: String?
    @State private var newName = ""
    @State private var revoking: AccountDevice?

    var body: some View {
        SettingsPage("Cuenta de la suite", symbol: "person.crop.circle", id: "account",
                     info: "La cuenta la guarda el agente de la suite. nüün nunca guarda una contraseña, un token ni una llave.", parts: parts) { part in
            if let notice = store.notice { banner(notice) }
            switch store.phase {
            case .unknown:
                ProgressView().controlSize(.small)
            case .signedOut:
                signedOut
            case .waiting(let w):
                waiting(w)
            case .signedIn:
                switch part {
                case "key": AccountSpaceSettings(store: store, showsNotes: false)
                case "notes": AccountSpaceSettings(store: store, showsNotes: true)
                case "projects":
                    AccountProjectsSettings(publisher: model.projectsPublisher, keyReady: store.space?.here == .ready) {
                        try await model.oneShot("code_projects_snapshot", [:])
                    }
                default: signedIn
                }
            }
        }
        .disabled(store.busy)
        .task { await store.refresh() }
        .confirmationDialog(revoking.map(revokeTitle) ?? "", isPresented: Binding(get: { revoking != nil }, set: { if !$0 { revoking = nil } }),
                            titleVisibility: .visible, presenting: revoking) { device in
            Button(device.current ? "Revocar y salir de la cuenta" : "Revocar", role: .destructive) {
                Task { await store.revoke(device) }
            }
            Button("Cancelar", role: .cancel) {}
        } message: { device in
            Text(device.current ? "Esta máquina sale de la cuenta: se borran aquí su llave y su sesión. Para volver, hay que entrar de nuevo."
                 : "Esa máquina sale de la cuenta y tendrá que volver a entrar.")
        }
    }

    /// Only once signed in; the devices waiting for the key call from their tab.
    private var parts: [SkinTab<String>] {
        guard case .signedIn = store.phase else { return [] }
        return [SkinTab("devices", "Máquinas", count: store.devices.count),
                SkinTab("key", "Llave", badge: store.space?.here == .ready ? store.space?.pending.count ?? 0 : 0), SkinTab("notes", "Notas")]
            + (model.projectsPublisher.isAvailable ? [SkinTab("projects", "Proyectos")] : [])
    }

    private func revokeTitle(_ device: AccountDevice) -> String {
        String(localized: "¿Revocar «\(device.name)»?")
    }

    @ViewBuilder private func banner(_ notice: SuiteAccountStore.Notice) -> some View {
        switch notice {
        case .revoked:
            Nu9veBanner(.warning, message: String(localized: "La cuenta quitó esta máquina: vuelve a entrar."))
        case .loginFailed(let message):
            Nu9veBanner(.danger, message: message.isEmpty ? String(localized: "No se pudo entrar.") : String(localized: "No se pudo entrar: \(message)"))
        case .offline:
            Nu9veBanner(.warning, message: String(localized: "Sin conexión con la cuenta."),
                        action: Nu9veInlineAction("Reintentar") { Task { await store.refresh() } })
        case .message(let message):
            // A cloud_error is the cloud's text: shown as is, nothing more.
            Nu9veBanner(.danger, message: message)
        }
    }

    private var signedOut: some View {
        Nu9veEmptyState("Esta máquina no ha entrado a la cuenta de la suite.", systemImage: "person.crop.circle.badge.questionmark",
                        action: Nu9veInlineAction("Entrar") { Task { await store.login() } }, compact: true)
    }

    private func waiting(_ w: AccountLoginWaiting) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Esperando a que termines en el navegador…")
            }
            Text("Si el navegador no se abrió, abre esta dirección:").font(.caption).foregroundStyle(.secondary)
            Text(verbatim: w.url.absoluteString).font(.caption.monospaced()).textSelection(.enabled).lineLimit(3)
            HStack {
                Button("Abrir en el navegador") { NSWorkspace.shared.open(w.url) }
                Button("Copiar") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(w.url.absoluteString, forType: .string)
                }
                Button("Cancelar") { Task { await store.cancelLogin() } }
            }
        }
    }

    private var signedIn: some View {
        VStack(alignment: .leading, spacing: 12) {
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 4) {
                GridRow {
                    Text("Cuenta").foregroundStyle(.secondary)
                    Text(verbatim: store.state?.principal ?? "—").textSelection(.enabled)
                }
                GridRow {
                    Text("Esta máquina").foregroundStyle(.secondary)
                    Text(verbatim: store.thisMachine?.name ?? "—")
                }
            }
            Nu9veSectionHeader("Máquinas de la cuenta", count: store.devices.count, loading: store.busy) {
                Button("Volver a consultar") { Task { await store.refresh() } }
            }
            if store.devices.isEmpty {
                Nu9veEmptyState("La cuenta no tiene máquinas que mostrar.", systemImage: "desktopcomputer", compact: true)
            }
            ForEach(store.devices) { device in
                row(device)
                Divider()
            }
            HStack(spacing: 6) {
                Button("Salir") { Task { await store.logout() } }
                SettingsInfo("Salir cierra la sesión en esta máquina; la máquina sigue en la cuenta. Revocarla la saca de la cuenta.")
            }
        }
    }

    @ViewBuilder private func row(_ device: AccountDevice) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: device.platform == "windows" ? "pc" : device.platform == "linux" ? "server.rack" : "laptopcomputer")
                .foregroundStyle(device.current ? palette.success : palette.muted)
            if renaming == device.id {
                TextField("Nombre", text: $newName).frame(maxWidth: 220)
                    .onSubmit { commitRename(device) }
                Button("Guardar") { commitRename(device) }
                    .disabled(newName.trimmingCharacters(in: .whitespaces).isEmpty)
                Button("Cancelar") { renaming = nil }
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(verbatim: device.name).fontWeight(.medium)
                        if device.current {
                            Text("Esta máquina").font(.caption).padding(.horizontal, 6).padding(.vertical, 1)
                                .background(palette.accentSoft, in: palette.control)
                        }
                    }
                    Text(verbatim: details(device)).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Renombrar") { newName = device.name; renaming = device.id }
                Button("Revocar…") { revoking = device }
            }
        }.padding(.vertical, 4)
    }

    private func commitRename(_ device: AccountDevice) {
        let name = newName
        renaming = nil
        Task { await store.rename(device, to: name) }
    }

    private func details(_ device: AccountDevice) -> String {
        let seen = device.lastSeenAt.flatMap(Self.date).map { String(localized: "visto \($0.formatted(.relative(presentation: .named)))") }
        return [device.platform.isEmpty ? nil : device.platform, seen].compactMap { $0 }.joined(separator: " · ")
    }

    private static func date(_ iso: String) -> Date? { try? Date(iso, strategy: .iso8601) }
}

/// Ajustes › Cuenta › «Publicar mis proyectos» (Proyectos en Navi P1b): off by default, for this Mac only. On, the
/// agent publishes this Mac's repos, sealed with the key of the person's files, when they change and on the daily
/// pass; Navi shows them. Only what the card shows travels: no folders, remote URLs, file names or diffs.
struct AccountProjectsSettings: View {
    @Environment(\.creatorPalette) private var palette
    @Bindable var publisher: ProjectsPublisher
    let keyReady: Bool
    let snapshot: @MainActor () async throws -> JSONValue

    var body: some View {
        if publisher.isAvailable {
            VStack(alignment: .leading, spacing: 8) {
                Nu9veSectionHeader("Proyectos en tus otros dispositivos")
                Toggle("Publicar mis proyectos", isOn: Binding(get: { publisher.enabled },
                                                               set: { on in Task { await publisher.setEnabled(on, snapshot: snapshot) } }))
                    .disabled(publisher.busy || publisher.unsupported || (!keyReady && !publisher.enabled))
                Text("Sólo en esta Mac. Tus repos de código con su rama y su estado (por subir, por bajar, cambios) viajan cifrados para verlos en Navi; nunca sus carpetas, la URL del remoto, los nombres de archivo ni los cambios.")
                    .font(.caption).foregroundStyle(.secondary)
                if publisher.unsupported {
                    Nu9veBanner(.info, message: String(localized: "El agente de esta Mac todavía no publica proyectos (hace falta la versión 0.14)."))
                } else if !keyReady && !publisher.enabled {
                    Text("Hace falta que esta Mac tenga la llave de tus archivos.").font(.caption).foregroundStyle(.secondary)
                }
                if let problem = publisher.problem {
                    Nu9veBanner(.warning, message: problem)
                } else if publisher.enabled, let due = publisher.dueAt.flatMap(Self.date) {
                    Text("Se publican \(due.formatted(.relative(presentation: .named))).").font(.caption).foregroundStyle(palette.muted)
                } else if publisher.enabled, let at = publisher.publishedAt.flatMap(Self.date) {
                    Text("Publicados \(at.formatted(.relative(presentation: .named))).").font(.caption).foregroundStyle(palette.muted)
                }
            }
            .task { await publisher.refresh() }
        }
    }

    private static func date(_ iso: String) -> Date? { try? Date(iso, strategy: .iso8601) }
}
