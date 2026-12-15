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
    /// The home the folders hang from (the QA root in QA): where `installed/` is read for the suite page.
    private(set) var home: URL?
    @ObservationIgnored private var watcher: ControllerFolderWatcher?
    @ObservationIgnored private var signal: RecordingSignalWatcher?
    @ObservationIgnored private static let profiles = MIDIProfile.bundled()

    func start() {
        guard watcher == nil else { return }
        let env = EngineEnvironment.values
        let home = URL(fileURLWithPath: env["HOME"] ?? NSHomeDirectory(), isDirectory: true)
        folder = SurfaceMaps.folder(environment: env, home: home)
        self.home = home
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

/// Fixed to the window (no page scroll): devices on the left, the selected device's face in the middle and an
/// inspector for what is selected on the right; each panel scrolls on its own (user, 2026-12-09).
struct ControllersView: View {
    @Environment(\.creatorPalette) private var palette
    @State var state = ControllersState()
    /// QA renders a fixture and never starts the watchers.
    var live = true
    /// nüün's own map: «Poner al día» on the Launchpad (ControllerCatchup.swift). nil in QA.
    var catchup: CatchupSurface?
    /// The device shown (`Device.id`); nil picks the first. The conflicts list replaces the face while it is on.
    @State var deviceID: String?
    @State private var showConflicts = false
    @State private var controlID: String?
    /// Only this app's controls are lit on the face; nil lights every app.
    @State private var appFilter: String?
    /// The suite page editor (surface §12) replaces the face while it is on.
    @State private var showSuitePage = false
    /// The suite's looks and groups (L2-nüün) replace the face and the inspector while they are on.
    @State var showLights = false
    @State var lights = SuiteLightsEditor()
    /// QA: what the lights editor opens with selected.
    var selectedLook: String?

    private var devices: [ControllerOverview.Device] { state.overview.people.flatMap(\.devices) }
    private var device: ControllerOverview.Device? { devices.first { $0.id == deviceID } ?? devices.first }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            PageHeader(title: "Controladores",
                       subtitle: "Qué app tiene cada control de tus aparatos MIDI y qué choca entre ellas. Cada app edita su propio mapa; aquí se editan la página y las luces de la suite.") {
                if let folder = state.folder {
                    Button("Mostrar la carpeta", systemImage: "folder") { NSWorkspace.shared.activateFileViewerSelecting([folder]) }
                        .disabled(!FileManager.default.fileExists(atPath: folder.path))
                }
            }
            if state.folder == nil {
                Label("Los mapas de controladores están desactivados: NU9VE_CONTROLLERS_DIR no es una ruta absoluta.", systemImage: "exclamationmark.triangle")
                    .font(.callout).foregroundStyle(palette.warning)
                Spacer()
            } else if state.overview.mapCount == 0 && !showSuitePage && !showLights {
                ContentUnavailableView("Ninguna app tiene mapas de controladores", systemImage: "slider.horizontal.3",
                                       description: Text("Cuando una app de la suite guarde su mapa, aparece aquí con sus controles."))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                if let catchup { CatchupToggle(surface: catchup).modifier(Panel(padding: 10)) }
                Button("Página de la suite", systemImage: "square.grid.3x3") { showSuitePage = true }
                if lights.isAvailable { Button("Luces de la suite", systemImage: "lightbulb.2") { showLights = true } }
            } else {
                HStack(alignment: .top, spacing: 12) {
                    sidebar.frame(width: 220)
                    if showLights {
                        SuiteLightsView(editor: lights, live: live, selection: selectedLook).frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        center.frame(maxWidth: .infinity, maxHeight: .infinity)
                        inspector.frame(width: 290)
                    }
                }
                .frame(maxHeight: .infinity)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onAppear { if live { state.start() } }
        .onDisappear { if live { state.stop() } }
        .onChange(of: deviceID) { controlID = nil; appFilter = nil }
    }

    // MARK: Devices

    private var sidebar: some View {
        let conflicts = state.overview.conflicts
        return VStack(alignment: .leading, spacing: 0) {
            Button { showConflicts = true; showSuitePage = false; showLights = false; controlID = nil } label: {
                HStack {
                    Label(conflicts.isEmpty ? "Sin conflictos" : "Conflictos",
                          systemImage: conflicts.isEmpty ? "checkmark.circle" : "exclamationmark.triangle")
                        .foregroundStyle(conflicts.isEmpty ? palette.success : palette.warning)
                    Spacer()
                    if !conflicts.isEmpty { Text("\(conflicts.count)").monospacedDigit().modifier(ChipPadding()) }
                }
                .padding(8).contentShape(Rectangle())
                .background(showConflicts ? palette.accent.opacity(0.18) : .clear, in: RoundedRectangle(cornerRadius: 6))
            }
            .buttonStyle(.plain).disabled(conflicts.isEmpty)
            Button { showSuitePage = true; showConflicts = false; showLights = false; controlID = nil } label: {
                Label("Página de la suite", systemImage: "square.grid.3x3")
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8).contentShape(Rectangle())
                    .background(showSuitePage ? palette.accent.opacity(0.18) : .clear, in: RoundedRectangle(cornerRadius: 6))
            }
            .buttonStyle(.plain)
            .help("Lo que muestra el Launchpad con todas las apps cerradas")
            if lights.isAvailable {
                Button { showLights = true; showSuitePage = false; showConflicts = false; controlID = nil } label: {
                    Label("Luces de la suite", systemImage: "lightbulb.2")
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(8).contentShape(Rectangle())
                        .background(showLights ? palette.accent.opacity(0.18) : .clear, in: RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plain)
                .help("Looks y grupos de luces de la suite, y los favoritos de nüün")
            }
            if !state.recording.isEmpty {
                Label("Graba ahora: \(state.recording.joined(separator: ", "))", systemImage: "record.circle")
                    .font(.caption).foregroundStyle(palette.danger).padding(.horizontal, 8).padding(.bottom, 4)
            }
            Divider().padding(.vertical, 4)
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(state.overview.people) { person in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(person.id == "_" ? "Sin perfil de persona" : "Perfil \(person.id)")
                                .font(.caption.weight(.semibold)).foregroundStyle(.secondary).padding(.horizontal, 8)
                            if person.devices.isEmpty {
                                Text("Ningún aparato en estos mapas.").font(.caption).foregroundStyle(.secondary).padding(.horizontal, 8)
                            }
                            ForEach(person.devices) { item in deviceRow(item) }
                        }
                    }
                }
            }
            Spacer(minLength: 0)
            if let catchup {
                Divider().padding(.vertical, 6)
                CatchupToggle(surface: catchup)
            }
        }
        .modifier(Panel(padding: 8))
        .frame(maxHeight: .infinity)
    }

    private func deviceRow(_ item: ControllerOverview.Device) -> some View {
        let picked = !showConflicts && !showSuitePage && !showLights && item.id == device?.id
        let clashes = conflicts(of: item).count
        return Button { deviceID = item.id; showConflicts = false; showSuitePage = false; showLights = false } label: {
            HStack(spacing: 8) {
                Image(systemName: "pianokeys").foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.model ?? item.match).lineLimit(1).fontWeight(picked ? .semibold : .regular)
                    Text(item.apps.joined(separator: ", ")).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
                if clashes > 0 { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(palette.warning).help("\(clashes) conflictos") }
            }
            .padding(8).contentShape(Rectangle())
            .background(picked ? palette.accent.opacity(0.18) : .clear, in: RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain)
    }

    // MARK: Face or conflicts

    @ViewBuilder private var center: some View {
        if showSuitePage, let folder = state.folder {
            SuitePageView(folder: folder, home: state.home ?? URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true))
        } else if showConflicts {
            ScrollView {
                ConflictList(conflicts: state.overview.conflicts) { conflict in
                    if let found = devices.first(where: { $0.person == conflict.person && $0.match == conflict.device }) {
                        deviceID = found.id
                        showConflicts = false
                        DispatchQueue.main.async { controlID = conflict.control }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .modifier(Panel())
        } else if let device {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(device.model ?? device.match).font(palette.heading(.headline))
                        Text("Puerto «\(device.match)»").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Picker("App", selection: $appFilter) {
                        Text("Todas las apps").tag(String?.none)
                        ForEach(device.apps, id: \.self) { Text($0).tag(String?.some($0)) }
                    }
                    .labelsHidden().fixedSize()
                    .help("Ilumina sólo los controles de una app")
                }
                if device.hasFace {
                    GeometryReader { proxy in
                        DeviceFace(device: device, size: proxy.size, selected: controlID, app: appFilter) { controlID = $0 }
                            .frame(width: proxy.size.width, height: proxy.size.height)
                    }
                    legend(device)
                } else {
                    controlList(device).frame(maxHeight: .infinity)
                }
            }
            .modifier(Panel())
        } else {
            Color.clear
        }
    }

    private func legend(_ device: ControllerOverview.Device) -> some View {
        HStack(spacing: 10) {
            ForEach(Array(device.apps.enumerated()), id: \.offset) { index, app in
                Label { Text(app).font(.caption) } icon: { RoundedRectangle(cornerRadius: 3).fill(DeviceFace.color(index, palette)).frame(width: 12, height: 12) }
            }
            Label { Text("Varias apps").font(.caption) } icon: { RoundedRectangle(cornerRadius: 3).fill(palette.warning).frame(width: 12, height: 12) }
            Label { Text("Cambio de página").font(.caption) } icon: { RoundedRectangle(cornerRadius: 3).strokeBorder(palette.ink, lineWidth: 2).frame(width: 12, height: 12) }
        }
    }

    /// A device without a face: its used controls as a list to pick from.
    private func controlList(_ device: ControllerOverview.Device) -> some View {
        let used = device.controls.filter { !$0.assignments.isEmpty || !$0.zones.isEmpty }
        return ScrollView {
            VStack(alignment: .leading, spacing: 2) {
                if used.isEmpty { Text("Ninguna app asigna controles de este aparato.").font(.caption).foregroundStyle(.secondary) }
                ForEach(used) { control in
                    Button { controlID = control.id } label: {
                        HStack {
                            Text(control.label).fontWeight(controlID == control.id ? .semibold : .regular)
                            Spacer()
                            Text(Set(control.assignments.map(\.app) + control.zones).sorted().joined(separator: ", ")).font(.caption).foregroundStyle(.secondary)
                        }
                        .padding(6).contentShape(Rectangle())
                        .background(controlID == control.id ? palette.accent.opacity(0.18) : .clear, in: RoundedRectangle(cornerRadius: 5))
                    }.buttonStyle(.plain)
                }
            }
        }
    }

    // MARK: Inspector

    private var inspector: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if let device, !showConflicts {
                    if let control = device.controls.first(where: { $0.id == controlID }) {
                        ControlInspector(device: device, control: control, conflicts: conflicts(of: device).filter { $0.control == control.id }) { controlID = nil }
                    } else {
                        DeviceInspector(device: device, conflicts: conflicts(of: device).count)
                    }
                } else {
                    Text("Elige un conflicto para ir a su aparato y su control.").font(.callout).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .modifier(Panel())
        .frame(maxHeight: .infinity)
    }

    private func conflicts(of device: ControllerOverview.Device) -> [ControllerOverview.Conflict] {
        state.overview.conflicts.filter { $0.person == device.person && $0.device == device.match }
    }
}

/// The selected device: its port, page control and what each app uses.
private struct DeviceInspector: View {
    @Environment(\.creatorPalette) private var palette
    let device: ControllerOverview.Device
    let conflicts: Int
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Aparato").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            LabeledContent("Modelo", value: device.model ?? String(localized: "Sin perfil conocido"))
            LabeledContent("Puerto", value: device.match)
            LabeledContent("Perfil", value: device.person == "_" ? String(localized: "Sin perfil de persona") : device.person)
            if let page = device.pageControl {
                LabeledContent("Cambio de página", value: device.controls.first { $0.id == page }?.label ?? page)
            } else {
                Text("Sin control de página").font(.caption).foregroundStyle(.secondary)
            }
            if conflicts > 0 {
                Label("\(conflicts) conflictos en este aparato", systemImage: "exclamationmark.triangle").foregroundStyle(palette.warning).font(.callout)
            }
            Divider()
            Text("Por app").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            ForEach(Array(device.apps.enumerated()), id: \.offset) { index, app in
                let used = device.controls.filter { c in c.assignments.contains { $0.app == app } || c.zones.contains(app) }
                let off = device.controls.contains { c in c.assignments.contains { $0.app == app && $0.disabled } }
                HStack {
                    RoundedRectangle(cornerRadius: 3).fill(DeviceFace.color(index, palette)).frame(width: 10, height: 10)
                    Text(app)
                    Spacer()
                    Text("\(used.count) controles").font(.caption).monospacedDigit().foregroundStyle(.secondary)
                    if off { Text("apagado").font(.caption2).foregroundStyle(.secondary) }
                }
            }
            Text("Elige un control en la cara para ver qué hace cada app con él.").font(.caption).foregroundStyle(.secondary)
        }
        .font(.callout)
    }
}

/// The selected control: every app's action on it, zones and the conflict, if any.
private struct ControlInspector: View {
    @Environment(\.creatorPalette) private var palette
    let device: ControllerOverview.Device
    let control: ControllerOverview.Control
    let conflicts: [ControllerOverview.Conflict]
    let close: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Control").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                Spacer()
                Button(action: close) { Image(systemName: "xmark") }.buttonStyle(.plain).help("Volver al aparato")
            }
            Text(control.label).font(palette.heading(.headline))
            if control.isPage { Label("Cambio de página de la suite", systemImage: "rectangle.stack").font(.caption) }
            if control.assignments.isEmpty && control.zones.isEmpty {
                Text("Libre: ninguna app lo usa.").font(.callout).foregroundStyle(.secondary)
            }
            ForEach(Array(control.assignments.enumerated()), id: \.offset) { _, assignment in
                VStack(alignment: .leading, spacing: 2) {
                    Text(assignment.app).font(.callout.weight(.medium))
                    Text(assignment.argument.map { "\(assignment.action) (\($0))" } ?? assignment.action)
                        .font(.caption).textSelection(.enabled)
                    HStack(spacing: 6) {
                        if assignment.whileRecording { Text("al grabar") }
                        if assignment.disabled { Text("mapa apagado") }
                    }.font(.caption2).foregroundStyle(.secondary)
                }
                .foregroundStyle(assignment.disabled ? .secondary : .primary)
            }
            if !control.zones.isEmpty {
                Label("Zona de \(control.zones.joined(separator: ", "))", systemImage: "square.on.square")
                    .font(.caption).foregroundStyle(control.zones.count > 1 ? palette.warning : .secondary)
            }
            if !conflicts.isEmpty {
                Divider()
                ConflictList(conflicts: conflicts)
            }
        }
    }
}

struct ConflictList: View {
    @Environment(\.creatorPalette) private var palette
    let conflicts: [ControllerOverview.Conflict]
    /// Goes to the conflict's device and control; nil in the inspector, already there.
    var pick: ((ControllerOverview.Conflict) -> Void)?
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
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .modifier(Panel(padding: 10))
                    .contentShape(Rectangle())
                    .onTapGesture { pick?(conflict) }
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

struct ChipPadding: ViewModifier {
    func body(content: Content) -> some View { content.padding(.horizontal, 8).padding(.vertical, 3).modifier(Chip()) }
}

/// The device's face from the profile's `layout` and each control's `grid` (column, row from the top-left, zero-based),
/// as large as its panel lets it. A cell picks its control; `app` lights only that app's controls.
struct DeviceFace: View {
    @Environment(\.creatorPalette) private var palette
    let device: ControllerOverview.Device
    var size = CGSize(width: 360, height: 360)
    var selected: String?
    var app: String?
    var pick: ((String) -> Void)?
    var body: some View {
        let columns = device.layout?[0] ?? 0, rows = device.layout?[1] ?? 0
        let gap: CGFloat = 4
        let side = max(16, min(64, min((size.width - gap * CGFloat(max(columns - 1, 0))) / CGFloat(max(columns, 1)),
                                        (size.height - gap * CGFloat(max(rows - 1, 0))) / CGFloat(max(rows, 1)))))
        let byCell = Dictionary(device.controls.compactMap { control -> (Cell, ControllerOverview.Control)? in
            guard let grid = control.grid, grid.count == 2 else { return nil }
            return (Cell(column: grid[0], row: grid[1]), control)
        }, uniquingKeysWith: { first, _ in first })
        Grid(horizontalSpacing: gap, verticalSpacing: gap) {
            ForEach(0..<rows, id: \.self) { row in
                GridRow {
                    ForEach(0..<columns, id: \.self) { column in
                        cell(byCell[Cell(column: column, row: row)], side: side)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("Cara de \(device.model ?? device.match)"))
    }
    private struct Cell: Hashable { let column: Int, row: Int }
    @ViewBuilder private func cell(_ control: ControllerOverview.Control?, side: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: max(3, side / 8))
        if let control {
            let apps = Array(Set(control.assignments.filter { !$0.disabled }.map(\.app) + control.zones)).sorted()
            let clash = apps.count > 1 || (control.isPage && !control.assignments.isEmpty)
            let dimmed = app.map { !apps.contains($0) } ?? false
            let fill = dimmed ? palette.raised.opacity(0.4)
                : clash ? palette.warning
                : apps.first.flatMap { app in device.apps.firstIndex(of: app) }.map { Self.color($0, palette) } ?? palette.raised.opacity(0.6)
            Text(apps.count > 1 && !dimmed ? "\(apps.count)" : "")
                .font(.system(size: max(9, side / 3), weight: .bold)).foregroundStyle(palette.onAccent)
                .frame(width: side, height: side)
                .background(fill, in: shape)
                .overlay(shape.strokeBorder(control.isPage ? palette.ink : .clear, lineWidth: 2))
                .overlay(shape.inset(by: -3).strokeBorder(selected == control.id ? palette.accent : .clear, lineWidth: 2))
                .contentShape(shape)
                .onTapGesture { pick?(control.id) }
                .help(help(control, apps: apps))
                .accessibilityElement().accessibilityLabel(Text(help(control, apps: apps)))
                .accessibilityAddTraits(.isButton)
        } else {
            Color.clear.frame(width: side, height: side)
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
