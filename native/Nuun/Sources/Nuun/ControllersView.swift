import Foundation
import Nu9veMIDI
import Nu9veRecording
import Nu9veSurface
import NuunCore
import SwiftUI

/// The suite's controller maps, read only (core suite-adoption «nüün: los controladores»; surface §1: nüün never edits
/// another app's map). Reads `controllers/` again on each change of the folder and on each recording signal, while
/// the view is open; in QA both folders hang from the QA root (EngineEnvironment).
@MainActor @Observable final class ControllersState {
    private(set) var overview = ControllerOverview.empty
    private(set) var folder: URL?
    private(set) var recording: [String] = []
    @ObservationIgnored private var watcher: ControllerFolderWatcher?
    @ObservationIgnored private var signal: RecordingSignalWatcher?
    @ObservationIgnored private static let profiles = MIDIProfile.bundled()

    func start() {
        guard watcher == nil else { return }
        let env = EngineEnvironment.values
        let home = URL(fileURLWithPath: env["HOME"] ?? NSHomeDirectory(), isDirectory: true)
        folder = SurfaceMaps.folder(environment: env, home: home)
        let signal = RecordingSignalWatcher(folder: RecordingSignal.directory(environment: env, home: home))
        signal.onChange = { [weak self] derived in
            self?.recording = derived.recordingApps
            self?.reload()
        }
        signal.start()
        self.signal = signal
        recording = signal.derived.recordingApps
        if let folder {
            let watcher = ControllerFolderWatcher(root: folder) { [weak self] in Task { @MainActor in self?.reload() } }
            watcher.start()
            self.watcher = watcher
        }
        reload()
    }

    func stop() {
        watcher?.stop(); watcher = nil
        signal?.stop(); signal = nil
    }

    func reload() {
        guard let folder else { overview = .empty; return }
        overview = .build(SurfaceMaps.read(folder), profiles: Self.profiles, recording: recording)
    }

    /// QA: a fixed overview, no folder or watcher.
    func show(_ overview: ControllerOverview, folder: URL?) { self.overview = overview; self.folder = folder }
}

struct ControllersView: View {
    @Environment(\.creatorPalette) private var palette
    @State var state = ControllersState()
    /// QA renders a fixture and never starts the watchers.
    var live = true
    /// nüün's own map: «Poner al día» on the Launchpad (ControllerCatchup.swift). nil in QA.
    var catchup: CatchupSurface?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            PageHeader(title: "Controladores",
                       subtitle: "Qué app tiene cada control de tus aparatos MIDI y qué choca entre ellas. Sólo lee: cada app edita su propio mapa.") {
                if let folder = state.folder {
                    Button("Mostrar la carpeta", systemImage: "folder") { NSWorkspace.shared.activateFileViewerSelecting([folder]) }
                        .disabled(!FileManager.default.fileExists(atPath: folder.path))
                }
            }
            if let catchup { CatchupToggle(surface: catchup) }
            if state.folder == nil {
                Label("Los mapas de controladores están desactivados: NU9VE_CONTROLLERS_DIR no es una ruta absoluta.", systemImage: "exclamationmark.triangle")
                    .font(.callout).foregroundStyle(palette.warning)
            } else if state.overview.mapCount == 0 {
                ContentUnavailableView("Ninguna app tiene mapas de controladores", systemImage: "slider.horizontal.3",
                                       description: Text("Cuando una app de la suite guarde su mapa, aparece aquí con sus controles."))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        if !state.recording.isEmpty {
                            Label("Graba ahora: \(state.recording.joined(separator: ", "))", systemImage: "record.circle")
                                .font(.callout).foregroundStyle(palette.danger)
                        }
                        ConflictList(conflicts: state.overview.conflicts)
                        ForEach(state.overview.people) { person in
                            VStack(alignment: .leading, spacing: 10) {
                                Text(person.id == "_" ? "Sin perfil de persona" : "Perfil \(person.id)").font(palette.heading(.headline))
                                if person.devices.isEmpty {
                                    Text("Ningún aparato en estos mapas.").font(.callout).foregroundStyle(.secondary)
                                }
                                ForEach(person.devices) { device in DeviceCard(device: device) }
                            }
                        }
                    }
                    .padding(.bottom, 16)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onAppear { if live { state.start() } }
        .onDisappear { if live { state.stop() } }
    }
}

struct ConflictList: View {
    @Environment(\.creatorPalette) private var palette
    let conflicts: [ControllerOverview.Conflict]
    var body: some View {
        if conflicts.isEmpty {
            Label("Sin conflictos entre los mapas.", systemImage: "checkmark.circle").font(.callout).foregroundStyle(palette.success)
        } else {
            VStack(alignment: .leading, spacing: 8) {
                Text("Conflictos").font(palette.heading(.headline))
                ForEach(conflicts) { conflict in
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: symbol(conflict.kind)).foregroundStyle(palette.warning).frame(width: 18)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(title(conflict.kind)).font(.callout.weight(.medium))
                            Text(detail(conflict)).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                            Text(winner(conflict.winner)).font(.caption).foregroundStyle(palette.accentText)
                        }
                    }
                    .modifier(Panel(padding: 10))
                }
            }
        }
    }
    private func symbol(_ kind: SurfaceMaps.Conflict.Kind) -> String {
        switch kind {
        case .zone: "square.on.square"
        case .reserved: "rectangle.stack"
        case .repeated: "repeat"
        case .unreadable: "doc.badge.ellipsis"
        }
    }
    private func title(_ kind: SurfaceMaps.Conflict.Kind) -> LocalizedStringKey {
        switch kind {
        case .zone: "Dos apps quieren el mismo control como zona"
        case .reserved: "Una acción en el control de cambio de página"
        case .repeated: "Un control repetido en un mapa"
        case .unreadable: "Un mapa que no se lee"
        }
    }
    private func detail(_ conflict: ControllerOverview.Conflict) -> String {
        var parts: [String] = []
        if conflict.person != "_" { parts.append(String(localized: "Perfil \(conflict.person)")) }
        if let device = conflict.device { parts.append(String(localized: "Aparato «\(device)»")) }
        if let control = conflict.controlLabel { parts.append(String(localized: "Control \(control)")) }
        parts.append(conflict.apps.joined(separator: ", "))
        return parts.joined(separator: " · ")
    }
    private func winner(_ winner: ControllerOverview.Conflict.Winner) -> String {
        switch winner {
        case .recording(let app): String(localized: "Gana \(app), porque está grabando")
        case .firstConnected: String(localized: "Gana la que grabe; si ninguna graba, la primera en conectarse")
        case .pageChange: String(localized: "Gana el cambio de página: el agente ignora esta acción")
        case .firstInMap: String(localized: "Gana la primera entrada del mapa")
        case .skipped: String(localized: "El agente se salta este mapa")
        }
    }
}

struct DeviceCard: View {
    @Environment(\.creatorPalette) private var palette
    let device: ControllerOverview.Device
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(device.model ?? device.match).font(.callout.weight(.semibold))
                    Text("Puerto «\(device.match)» · \(device.apps.joined(separator: ", "))").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if let page = device.pageControl {
                    let label = device.controls.first { $0.id == page }?.label ?? page
                    Label("Cambio de página: \(label)", systemImage: "rectangle.stack").font(.caption).modifier(ChipPadding())
                } else {
                    Text("Sin control de página").font(.caption).foregroundStyle(.secondary)
                }
            }
            if device.hasFace {
                DeviceFace(device: device)
                HStack(spacing: 10) {
                    ForEach(Array(device.apps.enumerated()), id: \.offset) { index, app in
                        Label { Text(app).font(.caption) } icon: { RoundedRectangle(cornerRadius: 3).fill(DeviceFace.color(index, palette)).frame(width: 12, height: 12) }
                    }
                    Label { Text("Varias apps").font(.caption) } icon: { RoundedRectangle(cornerRadius: 3).fill(palette.warning).frame(width: 12, height: 12) }
                    Label { Text("Cambio de página").font(.caption) } icon: { RoundedRectangle(cornerRadius: 3).strokeBorder(palette.ink, lineWidth: 2).frame(width: 12, height: 12) }
                }
            }
            let used = device.controls.filter { !$0.assignments.isEmpty || !$0.zones.isEmpty }
            if used.isEmpty {
                Text("Ninguna app asigna controles de este aparato.").font(.caption).foregroundStyle(.secondary)
            } else {
                Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 4) {
                    ForEach(used) { control in
                        GridRow {
                            Text(control.label).font(.caption.weight(.medium))
                            VStack(alignment: .leading, spacing: 1) {
                                ForEach(Array(control.assignments.enumerated()), id: \.offset) { _, assignment in
                                    Text(line(assignment)).font(.caption)
                                        .foregroundStyle(assignment.disabled ? .secondary : .primary)
                                }
                                if !control.zones.isEmpty {
                                    Text("Zona de \(control.zones.joined(separator: ", "))").font(.caption)
                                        .foregroundStyle(control.zones.count > 1 ? palette.warning : .secondary)
                                }
                            }
                        }
                    }
                }
                .textSelection(.enabled)
            }
        }
        .modifier(Panel())
    }
    private func line(_ assignment: ControllerOverview.Assignment) -> String {
        var text = "\(assignment.app): \(assignment.action)"
        if let argument = assignment.argument { text += " (\(argument))" }
        if assignment.whileRecording { text += " · " + String(localized: "al grabar") }
        if assignment.disabled { text += " · " + String(localized: "mapa apagado") }
        return text
    }
}

struct ChipPadding: ViewModifier {
    func body(content: Content) -> some View { content.padding(.horizontal, 8).padding(.vertical, 3).modifier(Chip()) }
}

/// The device's face from the profile's `layout` and each control's `grid` (column, row from the top-left, zero-based).
struct DeviceFace: View {
    @Environment(\.creatorPalette) private var palette
    let device: ControllerOverview.Device
    var body: some View {
        let columns = device.layout?[0] ?? 0, rows = device.layout?[1] ?? 0
        let byCell = Dictionary(device.controls.compactMap { control -> (Cell, ControllerOverview.Control)? in
            guard let grid = control.grid, grid.count == 2 else { return nil }
            return (Cell(column: grid[0], row: grid[1]), control)
        }, uniquingKeysWith: { first, _ in first })
        Grid(horizontalSpacing: 3, verticalSpacing: 3) {
            ForEach(0..<rows, id: \.self) { row in
                GridRow {
                    ForEach(0..<columns, id: \.self) { column in
                        cell(byCell[Cell(column: column, row: row)])
                    }
                }
            }
        }
        .frame(maxWidth: 360, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Cara de \(device.model ?? device.match)"))
    }
    private struct Cell: Hashable { let column: Int, row: Int }
    @ViewBuilder private func cell(_ control: ControllerOverview.Control?) -> some View {
        let shape = RoundedRectangle(cornerRadius: 4)
        if let control {
            let apps = Array(Set(control.assignments.filter { !$0.disabled }.map(\.app) + control.zones)).sorted()
            let clash = apps.count > 1 || (control.isPage && !control.assignments.isEmpty)
            let fill = clash ? palette.warning : apps.first.flatMap { app in device.apps.firstIndex(of: app) }.map { Self.color($0, palette) } ?? palette.raised.opacity(0.6)
            Text(apps.count > 1 ? "\(apps.count)" : "")
                .font(.system(size: 10, weight: .bold)).foregroundStyle(palette.onAccent)
                .frame(width: 30, height: 30)
                .background(fill, in: shape)
                .overlay(shape.strokeBorder(control.isPage ? palette.ink : .clear, lineWidth: 2))
                .help(help(control, apps: apps))
        } else {
            Color.clear.frame(width: 30, height: 30)
        }
    }
    /// One color per app of the device, in the order of `device.apps`.
    static func color(_ index: Int, _ palette: CreatorPalette) -> Color {
        [palette.accent, palette.info, palette.success, .purple, .teal, .pink][index % 6]
    }
    private func help(_ control: ControllerOverview.Control, apps: [String]) -> String {
        var text = control.label
        if control.isPage { text += " · " + String(localized: "cambio de página") }
        if !apps.isEmpty { text += " · " + apps.joined(separator: ", ") }
        return text
    }
}

/// nüün's only own map (surface §6: each app edits its file): «Poner al día» on Pad 1·8 of the Launchpad Pro.
private struct CatchupToggle: View {
    let surface: CatchupSurface
    @Environment(\.creatorPalette) private var palette
    @State private var on = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Toggle("«Poner al día» en el Launchpad (Pad 1·8)", isOn: $on)
                .onChange(of: on) { _, value in surface.setEnabled(value); on = surface.enabled }
                .disabled(surface.problem != nil)
            Text("Pad 1·8 abre «Poner al día». Con una pantalla abierta, abajo a la derecha (verde) da el paso siguiente y abajo a la izquierda (rojo) vuelve, cierra o pausa.")
                .font(.caption).foregroundStyle(.secondary)
            if let problem = surface.problem { Label(problem, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(palette.warning) }
        }
        .onAppear { on = surface.enabled }
    }
}
