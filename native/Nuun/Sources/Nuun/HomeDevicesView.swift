import NuMacShell
import SwiftUI
import NuunCore
import Nu9veAccount

/// Inicio › Equipos: at the foot of the right column, the devices of the suite account. One line each: its name and how
/// recently it was seen or, on another Mac that is here, how many recordings wait there. What can be done with one is
/// in its menu, and the rest of what is known (key, notes, agent) in «Detalles»; under the rows, only what asks
/// something of the person (22 dic). Approving and removing devices stays in Ajustes › Cuenta.
struct HomeDevicesSection: View {
    @Environment(\.creatorPalette) private var palette
    @Bindable var model: Model
    var collapsed: Binding<Bool>?
    @State private var renaming: SuiteDevices.Row?
    @State private var newName = ""
    @State private var details: String?
    @State private var disconnecting: SuiteDevices.Row?
    private var account: SuiteAccountStore { model.suiteAccount }

    private var summary: SuiteDevices.Summary {
        #if DEBUG
        if QAScreens.isRunning { return SuiteDevices.demo() }
        #endif
        return SuiteDevices.summary(available: account.isAvailable || model.suiteDevicesReader.searching, state: account.state, devices: account.devices,
                                    space: account.space, sync: account.sync, agent: model.suiteAgent,
                                    links: model.suiteLinks, captures: model.remoteCaptureDevices)
    }

    var body: some View {
        let summary = summary
        VStack(alignment: .leading, spacing: 8) {
            HomeSectionHeader(symbol: "laptopcomputer.and.iphone", title: "Equipos", detail: detail(summary),
                              collapsed: collapsed, count: summary.rows.isEmpty ? nil : summary.rows.count,
                              loading: account.busy || model.suiteDevicesReader.searching) {
                SquareIconButton("Actualizar", systemImage: "arrow.clockwise") { Task { await refresh(asking: true) } }
                SquareIconButton("Ajustes › Cuenta", systemImage: "person.crop.circle") { model.openSettings?("account") }
            }
            if collapsed?.wrappedValue != true {
                ForEach(summary.rows) { row in deviceRow(row, summary) }
                if summary.rows.isEmpty, summary.access.allSatisfy({ !$0.asksSomething }) {
                    Text("Buscando tus equipos…").font(.caption).foregroundStyle(.secondary)
                }
                if summary.agentOutdated { agentLine(summary) }
                ForEach(Array(summary.access.filter(\.asksSomething).enumerated()), id: \.offset) { _, item in accessLine(item) }
            }
        }
        .modifier(Panel())
        .task { await refresh() }
        .alert("Cambiar nombre", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("M1, M4…", text: $newName)
            Button("Guardar") { if let row = renaming { rename(row, to: newName) } }
            Button("Cancelar", role: .cancel) {}
        } message: {
            Text("Es el nombre de este equipo en toda la suite.")
        }
        .confirmationDialog("¿Desconectar \(disconnecting?.name ?? "")?",
                            isPresented: Binding(get: { disconnecting != nil }, set: { if !$0 { disconnecting = nil } })) {
            Button("Desconectar") {
                if let device = disconnecting?.deviceID { Task { await model.connectSuiteDevice(device, false) } }
            }
            Button("Cancelar", role: .cancel) {}
        } message: {
            Text("Esta Mac deja de ver sus grabaciones y de ofrecerle las suyas. Sigue en tu cuenta y puedes conectarla otra vez.")
        }
    }

    private func refresh(asking: Bool = false) async {
        // The person asks: a pass of the cloud too, which connects a Mac just approved.
        if asking {
            model.suiteDevicesReader.start()
            await account.syncNowQuietly()
            model.refreshRemoteCaptures()
        }
        await model.readSuiteDevices()
    }

    /// In the account, and here in this Mac's own file at once; another Mac takes it on its next pass.
    private func rename(_ row: SuiteDevices.Row, to name: String) {
        let name = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(64))
        guard !name.isEmpty, name != row.name, let device = account.devices.first(where: { $0.keyThumbprint == row.id }) else { return }
        Task {
            await account.rename(device, to: name)
            guard account.devices.first(where: { $0.keyThumbprint == row.id })?.name == name else {
                model.error = String(localized: "No se pudo cambiar el nombre. Revisa la conexión e inténtalo otra vez.")
                return
            }
            if row.current { model.renameSuiteDevice(name) }
        }
    }

    private func detail(_ summary: SuiteDevices.Summary) -> Text? {
        summary.pending > 0 ? Text("\(summary.pending) por aprobar") : nil
    }

    private func deviceRow(_ row: SuiteDevices.Row, _ summary: SuiteDevices.Summary) -> some View {
        HStack(spacing: 8) {
            Circle().fill(color(row)).frame(width: 7, height: 7)
                .accessibilityLabel(row.recordings > 0 ? Text("Conectada") : Text(presenceText(row.presence)))
            Image(systemName: symbol(row.platform)).foregroundStyle(.secondary).frame(width: 18)
            Text(verbatim: row.name).fontWeight(row.current ? .medium : .regular).lineLimit(1)
            if row.problem {
                Image(systemName: "exclamationmark.triangle").font(.caption).foregroundStyle(palette.warning)
                    .help("Hay un problema con sus notas: míralo en Detalles")
            }
            Spacer(minLength: 6)
            if row.recordings > 0, let device = row.deviceID {
                Button { model.showRemoteCaptures(device) } label: {
                    Text("\(row.recordings) grabaciones").font(.caption).padding(.horizontal, 7).padding(.vertical, 2)
                        .background(palette.info.opacity(0.16), in: Capsule())
                }
                .buttonStyle(.plain).help("Verlas en Stalker para traerlas")
            } else {
                Text(verbatim: row.current ? String(localized: "esta Mac") : seen(row))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            rowMenu(row)
        }
        .font(.callout)
        .popover(isPresented: Binding(get: { details == row.id }, set: { if !$0 { details = nil } }), arrowEdge: .leading) {
            detailsView(row, summary)
        }
    }

    private func rowMenu(_ row: SuiteDevices.Row) -> some View {
        Menu {
            if row.recordings > 0, let device = row.deviceID {
                Button("Traer grabaciones…", systemImage: "square.and.arrow.down") { model.showRemoteCaptures(device) }
            }
            if account.devices.contains(where: { $0.keyThumbprint == row.id }) {
                Button("Cambiar nombre…", systemImage: "pencil") { newName = row.name; renaming = row }
            }
            Button("Detalles", systemImage: "info.circle") { details = row.id }
            if let device = row.deviceID {
                Divider()
                if row.connection == .off {
                    Button("Conectar", systemImage: "link") { Task { await model.connectSuiteDevice(device, true) } }
                } else {
                    Button("Desconectar…", systemImage: "minus.circle") { disconnecting = row }
                }
            }
        } label: {
            Image(systemName: "ellipsis").frame(width: 20, height: 18).contentShape(Rectangle())
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
        .help("Acciones de este equipo").accessibilityLabel(Text("Acciones de \(row.name)"))
    }

    private func detailsView(_ row: SuiteDevices.Row, _ summary: SuiteDevices.Summary) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(verbatim: row.name).font(.headline)
            if let connection = row.connection { fact("point.3.connected.trianglepath.dotted", connectionText(connection)) }
            if !row.current {
                fact("clock", Text("Visto: \(seen(row))"))
                fact(row.holdsKey ? "key" : "key.slash", row.holdsKey ? Text("Tiene la llave del espacio") : Text("No tiene la llave del espacio"))
            }
            ForEach(row.feeds, id: \.app) { feed in
                fact(feed.state == "ok" ? "note.text" : "exclamationmark.triangle", Text(verbatim: feedText(feed)))
            }
            if row.current {
                agentLine(summary)
                ForEach(Array(summary.access.enumerated()), id: \.offset) { _, item in accessLine(item) }
            }
        }
        .padding(14).frame(width: 320, alignment: .leading)
    }

    private func fact(_ symbol: String, _ text: Text) -> some View {
        Label { text.fixedSize(horizontal: false, vertical: true) } icon: { Image(systemName: symbol) }
            .font(.caption).foregroundStyle(.secondary)
    }

    private func connectionText(_ connection: SuiteDevices.Connection) -> Text {
        switch connection {
        case .here(0): Text("Conectada con esta Mac. No hay grabaciones por traer.")
        case .here(let n): Text("Conectada con esta Mac. \(n) grabaciones por traer.")
        case .away: Text("No está en esta red. Se conecta sola cuando vuelva.")
        case .off: Text("La desconectaste de esta Mac.")
        case .notYet: Text("Todavía no se conecta: apruébala en Ajustes › Cuenta o actualiza nüün en esa Mac.")
        }
    }

    @ViewBuilder private func agentLine(_ summary: SuiteDevices.Summary) -> some View {
        if !summary.agentVersion.isEmpty {
            HStack(spacing: 6) {
                Image(systemName: summary.agentOutdated ? "arrow.down.circle" : "checkmark.circle")
                    .foregroundStyle(summary.agentOutdated ? palette.warning : palette.success)
                Text(summary.agentOutdated ? "Agente \(summary.agentVersion) · hay una versión nueva" : "Agente \(summary.agentVersion) al día")
                Spacer(minLength: 0)
                if summary.agentOutdated { Button("Ajustes…") { model.openSettings?("suite") }.buttonStyle(.link) }
            }
            .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func accessLine(_ item: SuiteDevices.Access) -> some View {
        let (symbol, text): (String, Text) = switch item {
        case .noAgent: ("bolt.horizontal.circle", Text("Sin el agente de la suite: esta Mac no comparte nada."))
        case .signedOut: ("person.crop.circle.badge.xmark", Text("Sin sesión en la cuenta: esta Mac no comparte nada."))
        case .holdsKey: ("key", Text("Esta Mac tiene la llave del espacio y puede aprobar equipos."))
        case .waitsForApproval: ("hourglass", Text("Esta Mac espera que otro equipo la apruebe."))
        case .noSpace: ("key.slash", Text("La cuenta todavía no tiene llave del espacio."))
        case .pending(let n): ("person.badge.clock", Text("\(n) equipos esperan aprobación en Ajustes › Cuenta."))
        case .bringsNotes(let n): ("tray.and.arrow.down", Text("Trae las notas de \(n) equipos a la Bandeja."))
        case .bringsNothing: ("tray", Text("No trae notas de otros equipos."))
        case .keepsRetired(let devices, let notes):
            ("clock.arrow.circlepath", Text("Guarda \(notes) notas de \(devices) equipos que ya no están en la cuenta. Se ven en la Bandeja; Ajustes › Cuenta las quita."))
        case .waitsForNotes(let device): ("exclamationmark.triangle", Self.silentPhone(device))
        case .publishesNotes(let apps): ("tray.and.arrow.up", Text("Publica las notas de \(apps.formatted(.list(type: .and))) para tus otros equipos."))
        }
        return HStack(spacing: 6) {
            Label { text } icon: { Image(systemName: symbol) }.lineLimit(2)
            if item == .noAgent, model.suiteAgent.offersInstall {
                Spacer(minLength: 0)
                // nu9ve-agent-v1 §3.2: offered where it is missing, also after «Ahora no».
                Button("Activar…") { Task { _ = await model.agentOffer.requireAgent() } }.buttonStyle(.link)
            }
        }
        .font(.caption).foregroundStyle(.secondary)
    }

    /// Said here and in Notas rápidas, where the missing notes are looked for.
    static func silentPhone(_ device: String) -> Text {
        Text("\(device) está aprobado, pero no ha mandado notas. En Navi, abre Ajustes › Cuenta Fractos y activa «Mis notas en mis Macs».")
    }

    /// Green, here: a Mac connected now, or a device seen in the last minutes.
    private func color(_ row: SuiteDevices.Row) -> Color {
        if case .here? = row.connection { return palette.success }
        switch row.presence {
        case .online: return palette.success
        case .today: return palette.info
        case .earlier, .unknown: return Color.secondary.opacity(0.5)
        }
    }

    private func presenceText(_ presence: SuiteDevices.Presence) -> LocalizedStringKey {
        switch presence {
        case .online: "En línea"
        case .today: "Visto hoy"
        case .earlier: "Visto antes"
        case .unknown: "Sin datos"
        }
    }

    private func symbol(_ platform: String) -> String {
        switch platform.lowercased() {
        case "ios", "iphone": "iphone"
        case "ipados": "ipad"
        case "windows": "pc"
        case "linux": "server.rack"
        default: "laptopcomputer"
        }
    }

    private func seen(_ row: SuiteDevices.Row) -> String {
        if row.current { return String(localized: "ahora") }
        guard let date = row.lastSeen else { return String(localized: "sin datos") }
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .short
        return formatter.localizedString(for: date, relativeTo: Date())
    }

    private func feedText(_ feed: SuiteDevices.Feed) -> String {
        let when = feed.lastChange.map { RelativeDateTimeFormatter().localizedString(for: $0, relativeTo: Date()) } ?? "—"
        return String(localized: "Notas de \(feed.app): \(when)") + (feed.state == "ok" ? "" : " · \(feed.state)")
    }
}
