import Foundation
import NuMacShell
import NuunCore
import SwiftUI

/// Controladores → «Página de la suite» (surface §12, agent 0.8.0): the editor of what the Launchpad shows with
/// every app closed. It writes only `suitePage` in `controllers/suite.json`, the one file nüün edits there.
struct SuitePageView: View {
    @Environment(\.creatorPalette) private var palette
    let folder: URL
    let home: URL
    @State private var page: SuitePage?
    @State private var saved: SuitePage?
    @State private var installed: [String] = []
    @State private var appColors: [String: String] = [:]
    @State private var control: String?
    @State private var problem: String?
    @State private var status = ""
    @AppStorage("suitePage.proposalDismissed.2026-12-14") private var proposalDismissed = false

    private var dirty: Bool { page != saved }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Página de la suite").font(palette.heading(.headline))
                    Text("Lo que muestra el Launchpad con todas las apps cerradas. La pone el agente; con una app abierta, «Session» la deja al final del recorrido.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                if page != nil {
                    Toggle("Encendida", isOn: Binding(get: { page?.enabled ?? false }, set: { page?.enabled = $0 }))
                        .toggleStyle(.switch).fixedSize()
                }
            }
            if let problem { Nu9veBanner(.warning, message: problem) }
            if let saved, saved != .proposal, page == saved, !proposalDismissed {
                Nu9veBanner(.info, message: String(localized: "Hay una página por omisión nueva: las apps de la suite en la columna izquierda, cada una con su color, y Fractos abajo. Aplicarla reemplaza la tuya; revísala y guarda."),
                            action: Nu9veInlineAction("Ver la de omisión") { page = .proposal; control = nil },
                            onClose: { proposalDismissed = true })
            }
            if let current = page {
                HStack(alignment: .top, spacing: 12) {
                    grid(current).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    ScrollView { inspector(current) }.frame(width: 280)
                }
                .frame(maxHeight: .infinity)
                HStack {
                    Button("Usar la de omisión") { page = .proposal; control = nil }
                        .help("Las apps de la suite en la columna izquierda, en orden alfabético, y Fractos abajo; Stalker abre sus Controles; grabar y nota de voz arriba a la derecha; escenas favoritas abajo a la izquierda")
                    Button("Quitar la página", role: .destructive) { save(nil) }
                    Spacer()
                    if !status.isEmpty { Text(status).font(.caption).foregroundStyle(.secondary) }
                    Button("Descartar") { page = saved }.disabled(!dirty)
                    Button("Guardar") { save(page) }.buttonStyle(Nu9veButtonStyle(prominent: true)).disabled(!dirty)
                }
            } else {
                Nu9veEmptyState("Sin página de la suite: con todas las apps cerradas, el Launchpad queda apagado.", systemImage: "square.grid.3x3")
                HStack {
                    Button("Usar la de omisión") { writeDefault() }.buttonStyle(Nu9veButtonStyle(prominent: true))
                        .help("Las apps de la suite en la columna izquierda, en orden alfabético, y Fractos abajo; Stalker abre sus Controles; grabar y nota de voz arriba a la derecha; escenas favoritas abajo a la izquierda")
                    Button("Empezar vacía") { page = SuitePage() }
                }
                Spacer()
            }
        }
        .modifier(Panel())
        .task { load() }
    }

    private func load() {
        installed = SuitePage.installedApps(home: home)
        appColors = SuitePage.installedColors(home: home)
        do {
            saved = try SuitePage.read(folder: folder)
            page = saved
            problem = nil
        } catch {
            problem = String(localized: "controllers/suite.json no es JSON válido: nüün no lo toca hasta que se arregle.")
        }
    }

    /// Only with no `suitePage` in the file: never over a page the person already has.
    private func writeDefault() {
        do {
            if try SuitePage.writeDefault(folder: folder) {
                status = String(localized: "Guardada: el agente la aplica en el acto.")
            }
            load()
        } catch {
            status = String(localized: "No se pudo guardar: \(error.localizedDescription)")
        }
    }

    private func save(_ next: SuitePage?) {
        do {
            try SuitePage.write(next, folder: folder)
            saved = next
            page = next
            status = next == nil ? String(localized: "Página quitada.") : String(localized: "Guardada: el agente la aplica en el acto.")
        } catch {
            status = String(localized: "No se pudo guardar: \(error.localizedDescription)")
        }
    }

    // MARK: Face

    private func grid(_ current: SuitePage) -> some View {
        let cells = current.preview(installed: installed, colors: appColors)
        return GeometryReader { proxy in
            let side = max(20, min((proxy.size.width - 9 * 5 - 12) / 9, (proxy.size.height - 9 * 5 - 12) / 9))
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top, spacing: 12) {
                    VStack(spacing: 5) { ForEach(1...8, id: \.self) { cell("left-\($0)", cells, side: side, round: true) } }
                    VStack(spacing: 5) {
                        ForEach(1...8, id: \.self) { row in
                            HStack(spacing: 5) { ForEach(1...8, id: \.self) { column in cell("pad-\(row)-\(column)", cells, side: side) } }
                        }
                    }
                }
                HStack(spacing: 5) { ForEach(1...8, id: \.self) { cell("bottom-\($0)", cells, side: side, round: true) } }
                    .padding(.leading, side + 12)
            }
            .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
        }
    }

    private func cell(_ id: String, _ cells: [String: SuitePage.Cell], side: CGFloat, round: Bool = false) -> some View {
        let item = cells[id]
        let fill: Color = item.map { color($0) } ?? Color.secondary.opacity(0.25)
        return Button { control = id } label: {
            ZStack {
                RoundedRectangle(cornerRadius: round ? side / 2 : 5).fill(fill.opacity(item == nil ? 1 : 0.85))
                if let item {
                    Image(systemName: symbol(item.kind)).font(.system(size: side * 0.35, weight: .semibold))
                        .foregroundStyle(.black.opacity(0.75))
                }
                if control == id { RoundedRectangle(cornerRadius: round ? side / 2 : 5).stroke(palette.ink, lineWidth: 2) }
            }
            .frame(width: side, height: side)
        }
        .buttonStyle(.plain)
        .help(item.map { describe($0) } ?? id)
        .accessibilityLabel(item.map { describe($0) } ?? id)
    }

    private func symbol(_ kind: SuitePage.CellKind) -> String {
        switch kind {
        case .open, .fillApp: "app"
        case .appAction: "bolt.fill"
        case .look, .fillLook: "lightbulb.fill"
        }
    }

    private func describe(_ cell: SuitePage.Cell) -> String {
        let app = Tray.appName(cell.app)
        switch cell.kind {
        case .open: return String(localized: "Abrir \(app)")
        case .fillApp: return String(localized: "Abrir \(app) (relleno)")
        case .appAction: return String(localized: "\(app): \(cell.detail)")
        case .look: return String(localized: "Escena \(cell.detail) de \(app)")
        case .fillLook: return String(localized: "Escena favorita de \(app) (relleno)")
        }
    }

    private func color(_ cell: SuitePage.Cell) -> Color {
        switch cell.color {
        case "red": .red
        case "orange": .orange
        case "yellow": .yellow
        case "green": .green
        case "cyan": .cyan
        case "blue": .blue
        case "purple": .purple
        case "pink": .pink
        case "white": .white
        default:
            switch cell.kind {
            case .open, .fillApp: palette.accent
            case .look, .fillLook: .yellow
            case .appAction: .white
            }
        }
    }

    // MARK: Inspector

    @ViewBuilder private func inspector(_ current: SuitePage) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if let control {
                Nu9veSectionHeader("Control \(control)")
                let mapping = current.mapping(control)
                Picker("Acción", selection: Binding(
                    get: { mapping?.action.rawValue ?? "" },
                    set: { raw in
                        let action = SuitePage.Action(rawValue: raw)
                        page?.set(control, action.map { SuitePage.Mapping(control: control, action: $0, app: mapping?.app ?? installed.first ?? "") })
                    })) {
                    Text("Nada (o relleno)").tag("")
                    Text("Abrir una app").tag(SuitePage.Action.open.rawValue)
                    Text("Acción de una app").tag(SuitePage.Action.appAction.rawValue)
                    Text("Escena de luces").tag(SuitePage.Action.look.rawValue)
                }
                if let mapping { fields(mapping) }
            } else {
                Text("Elige un control para asignarle una acción.").font(.callout).foregroundStyle(.secondary)
            }
            Divider()
            fills(current)
        }
        .textFieldStyle(.roundedBorder)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func binding(_ mapping: SuitePage.Mapping, _ key: WritableKeyPath<SuitePage.Mapping, String>) -> Binding<String> {
        Binding(get: { mapping[keyPath: key] }, set: { value in
            var next = mapping
            next[keyPath: key] = value
            page?.set(mapping.control, next)
        })
    }

    @ViewBuilder private func fields(_ mapping: SuitePage.Mapping) -> some View {
        Picker("App", selection: binding(mapping, \.app)) {
            ForEach(Array(Set(installed + [mapping.app])).filter { !$0.isEmpty }.sorted(), id: \.self) { app in
                Text(verbatim: installed.contains(app) ? Tray.appName(app) : "\(Tray.appName(app)) ⚠︎").tag(app)
            }
        }
        if !installed.contains(mapping.app) {
            Text("Esta app no está registrada en installed/: el agente no la puede abrir y el control queda apagado.")
                .font(.caption).foregroundStyle(palette.warning).fixedSize(horizontal: false, vertical: true)
        }
        switch mapping.action {
        case .open:
            TextField("URL de una vista (opcional)", text: binding(mapping, \.url))
                .help("Una URL con el esquema propio de la app, si tiene uno. Vacío abre su Inicio.")
            TextField("Atajo de teclado (opcional)", text: binding(mapping, \.keys))
                .help("Por ejemplo cmd+shift+k. El agente lo manda con la app al frente y pide el permiso de Accesibilidad.")
        case .appAction:
            TextField("Acción del catálogo", text: binding(mapping, \.appAction))
                .help("Por ejemplo recording.toggle o notes.capture")
            TextField("Argumento (opcional)", text: binding(mapping, \.argument))
        case .look:
            TextField("Id de la escena", text: binding(mapping, \.look))
        }
        Picker("Color", selection: binding(mapping, \.color)) {
            Text(mapping.action == .open ? "El de la app" : "Por omisión").tag("")
            ForEach(SuitePage.colors, id: \.self) { Text(verbatim: $0).tag($0) }
        }
    }

    @ViewBuilder private func fills(_ current: SuitePage) -> some View {
        Nu9veSectionHeader("Relleno automático")
        Text("Llena los controles libres de la lista, en orden. Lo puesto a mano va primero.")
            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        ForEach(current.fills.indices, id: \.self) { index in
            let fill = current.fills[index]
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(fill.with == "apps" ? "Apps instaladas" : "Escenas favoritas").font(.callout.weight(.medium))
                    Spacer()
                    Button { page?.fills.remove(at: index) } label: { Image(systemName: "minus.circle") }
                        .buttonStyle(.borderless).accessibilityLabel("Quitar el relleno")
                }
                TextField("Controles", text: Binding(get: { fill.controls.joined(separator: ", ") },
                                                    set: { page?.fills[index].controls = Self.list($0) }))
                if fill.with == "looks" {
                    TextField("De las apps", text: Binding(get: { fill.from.joined(separator: ", ") },
                                                           set: { page?.fills[index].from = Self.list($0) }))
                } else {
                    order(fill, index: index)
                }
            }
        }
        HStack {
            Button("Apps instaladas", systemImage: "plus") { page?.fills.append(.init(with: "apps", controls: [])) }
            Button("Escenas", systemImage: "plus") { page?.fills.append(.init(with: "looks", from: ["nuun"], controls: [])) }
        }
        .controlSize(.small)
    }

    /// `order` of an apps fill (surface §12.2, agent 0.10.1): drag to reorder; apps not in it go after, alphabetically.
    @ViewBuilder private func order(_ fill: SuitePage.Fill, index: Int) -> some View {
        Text("Orden: arrastra para cambiarlo. Las apps que no están en la lista van después, en orden alfabético.")
            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        List {
            ForEach(fill.order, id: \.self) { app in
                HStack {
                    Image(systemName: "line.3.horizontal").foregroundStyle(.secondary)
                    Text(verbatim: installed.contains(app) ? Tray.appName(app) : "\(Tray.appName(app)) · \(String(localized: "sin instalar"))")
                        .foregroundStyle(installed.contains(app) ? .primary : .secondary)
                    Spacer()
                    Button { page?.fills[index].order.removeAll { $0 == app } } label: { Image(systemName: "minus.circle") }
                        .buttonStyle(.borderless).accessibilityLabel("Quitar \(Tray.appName(app)) del orden")
                }
            }
            .onMove { from, to in page?.fills[index].order.move(fromOffsets: from, toOffset: to) }
        }
        .frame(height: CGFloat(max(1, fill.order.count)) * 26 + 8)
        let missing = Array(Set(installed + SuitePage.suiteOrder).subtracting(fill.order)).sorted()
        if !missing.isEmpty {
            Menu("Añadir al orden") {
                ForEach(missing, id: \.self) { app in
                    Button(Tray.appName(app)) { page?.fills[index].order.append(app) }
                }
            }
            .controlSize(.small).fixedSize()
        }
    }

    private static func list(_ text: String) -> [String] {
        text.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }
}
