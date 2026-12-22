import NuMacShell
import SwiftUI
import NuunCore
import Nu9veAccount

/// Inicio › Equipos (fase 3 de la revisión del 18 dic): at the foot of the right column, the devices of the suite
/// account with how recently each was seen, which hold the space's key and whose notes reach this Mac, the agent of
/// this Mac and what this Mac gives access to. Read only; everything that changes something stays in Ajustes › Cuenta.
struct HomeDevicesSection: View {
    @Environment(\.creatorPalette) private var palette
    @Bindable var model: Model
    var collapsed: Binding<Bool>?
    private var account: SuiteAccountStore { model.suiteAccount }

    private var summary: SuiteDevices.Summary {
        #if DEBUG
        if QAScreens.isRunning { return SuiteDevices.demo() }
        #endif
        return SuiteDevices.summary(available: account.isAvailable, state: account.state, devices: account.devices,
                                    space: account.space, sync: account.sync, agent: model.suiteAgent)
    }

    var body: some View {
        let summary = summary
        VStack(alignment: .leading, spacing: 8) {
            HomeSectionHeader(symbol: "laptopcomputer.and.iphone", title: "Equipos", detail: detail(summary),
                              collapsed: collapsed, count: summary.rows.isEmpty ? nil : summary.rows.count,
                              loading: account.busy) {
                SquareIconButton("Actualizar", systemImage: "arrow.clockwise") { Task { await refresh() } }
                SquareIconButton("Ajustes › Cuenta", systemImage: "person.crop.circle") { model.openSettings?("account") }
            }
            if collapsed?.wrappedValue != true {
                ForEach(summary.rows) { row in deviceRow(row) }
                agentLine(summary)
                ForEach(Array(summary.access.enumerated()), id: \.offset) { _, item in accessLine(item) }
            }
        }
        .modifier(Panel())
        .task { await refresh() }
    }

    private func refresh() async {
        account.checkAvailability()
        await account.refresh()
        await model.loadSuiteAgent()
    }

    private func detail(_ summary: SuiteDevices.Summary) -> Text? {
        guard !summary.rows.isEmpty else { return nil }
        var parts = [String(localized: "\(summary.online) en línea")]
        if summary.pending > 0 { parts.append(String(localized: "\(summary.pending) por aprobar")) }
        return Text(verbatim: parts.joined(separator: " · "))
    }

    private func deviceRow(_ row: SuiteDevices.Row) -> some View {
        HStack(spacing: 8) {
            Circle().fill(color(row.presence)).frame(width: 7, height: 7)
                .accessibilityLabel(Text(presenceText(row.presence)))
            Image(systemName: symbol(row.platform)).foregroundStyle(.secondary).frame(width: 18)
            Text(verbatim: row.name).fontWeight(row.current ? .medium : .regular).lineLimit(1)
            if row.current { Text("esta Mac").font(.caption).foregroundStyle(.secondary) }
            if row.holdsKey {
                Image(systemName: "key.fill").font(.caption).foregroundStyle(.secondary).help("Tiene la llave del espacio")
            }
            if row.problem {
                Image(systemName: "exclamationmark.triangle").font(.caption).foregroundStyle(palette.warning)
                    .help(Text(verbatim: row.feeds.filter { $0.state != "ok" }.map { "\($0.app): \($0.state)" }.joined(separator: "\n")))
            }
            Spacer(minLength: 6)
            Text(verbatim: seen(row)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }
        .font(.callout)
        .help(Text(verbatim: feedsHelp(row)))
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

    private func color(_ presence: SuiteDevices.Presence) -> Color {
        switch presence {
        case .online: palette.success
        case .today: palette.info
        case .earlier, .unknown: Color.secondary.opacity(0.5)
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

    private func feedsHelp(_ row: SuiteDevices.Row) -> String {
        guard !row.feeds.isEmpty else { return row.name }
        return ([row.name] + row.feeds.map { feed in
            let when = feed.lastChange.map { RelativeDateTimeFormatter().localizedString(for: $0, relativeTo: Date()) } ?? "—"
            return String(localized: "Notas de \(feed.app): \(when)")
        }).joined(separator: "\n")
    }
}
