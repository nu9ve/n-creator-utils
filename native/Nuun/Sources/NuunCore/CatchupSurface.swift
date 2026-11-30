import Foundation
import Nu9veMIDI
import Nu9veSurface
import OSLog

// nüün on the suite's controller (core docs/surface-effects-next.md §5, phase E2). nüün is a client of
// nu9ve-surface-v1 with three actions on the Launchpad Pro: `catchup.start` («Poner al día», `pad-1-8`) and, while a
// screen that asks for a decision is open, the green step (`nuun.confirm`, `pad-8-8`) and the red one (`nuun.cancel`,
// `pad-8-1`), which press the screen's own buttons. The agent owns the device, its clock, the layers and the recording
// dimming (surface §4.1); the agent going away, the device leaving or changing mode are the agent's and SurfaceClient's
// (§4.2, §7). nüün only says what it means now.
//
// Decided by the user (2026-11-29): the button opens «Poner al día» on screen, as the app's button does; green moves
// one step per press (Revisar selección → Calcular impacto → Aplicar lote, and the ingest of a pending item with its
// default flow); red goes back a step, closes from the first one and pauses while it applies. Nothing is applied that
// the screen did not show. In the compact window (the ingest), the same button is «Transferir», in the suite's green:
// the same step as green, with `converge` while a plan waits and `glow` while it copies (decided by the user, same day;
// a lines effect is asked of the core for the next minor version).

/// What the buttons and the effects mean, as a pure function of nüün's state (proposal §5).
public struct CatchupCycle: Equatable, Sendable {
    public enum Phase: Equatable, Sendable {
        case idle
        /// The batch runs, with the record's progress (0–1, `action_progress`).
        case running(Double)
        /// It ended well: the closing animation plays once.
        case finishing
        /// It failed: a short warning, no celebration.
        case failed
    }

    /// Which of nüün's screens is in front of the person.
    public enum Screen: Equatable, Sendable {
        /// Inicio, with nothing open over it.
        case home
        /// The «Poner al día» sheet.
        case sheet
        /// Another screen with a step to take on the controller (the ingest).
        case panel
        /// Anything else, or the window is not shown.
        case other
    }

    public static let action = "catchup.start", confirm = "nuun.confirm", cancel = "nuun.cancel"
    /// Decision 1 of the proposal (§6): the button and the top right 4×4 of the grid. Green and red: the bottom corners.
    public static let anchor = "pad-1-8", confirmControl = "pad-8-8", cancelControl = "pad-8-1"
    /// Effect ids. `catchup` goes from particles to converge by replacement, so the agent keeps its phase.
    public static let sparks = "catchup", glow = "catchup.glow", burst = "catchup.burst", done = "catchup.done"
    /// Green and red: medium sparks around each while they can be pressed, and a big burst from the one pressed
    /// (asked by the user, 2026-11-30).
    public static let confirmSparks = "confirm.sparks", cancelSparks = "cancel.sparks", pressed = "step.burst"
    static let steady: Set<String> = [sparks, glow, confirmSparks, cancelSparks]

    public var phase: Phase = .idle
    public var screen: Screen = .other
    /// Files «Poner al día» would copy now.
    public var pending = 0
    /// An operation runs: the button cannot open anything and green waits.
    public var busy = false
    /// The theme's color, and the closest of the nine.
    public var color: MIDIColor = .cyan
    public var rgb: MIDILight.RGB?
    /// The compact window is in front, on the ingest: the button is «Transferir».
    public var compact = false
    /// A plan waits on screen for the next step.
    public var awaiting = false
    /// The ingest copies, with its progress (0–1); nil when it does not.
    public var transfer: Double?

    public init() {}

    /// «Transferir»: the compact ingest in front.
    public var transferring: Bool { screen == .panel && compact }

    /// Decision 4 (§6): `min(1, pending / 200)`; nothing pending, no particles.
    public static func energy(_ pending: Int) -> Double { min(1, Double(max(0, pending)) / 200) }

    /// A soft glow that grows with the progress, in steps of 0.05 so a busy record does not resend the effect
    /// on every read (the effect changes when its meaning changes, §3).
    public static func glowLevel(_ fraction: Double) -> Double {
        let level = 0.1 + 0.5 * min(1, max(0, fraction))
        return (level * 20).rounded() / 20
    }

    var running: Bool { if case .running = phase { true } else { false } }
    /// Green and red have something to press.
    public var stepping: Bool { screen == .sheet || screen == .panel }

    /// The lights of the three actions.
    public var states: [SurfaceClient.State] {
        let light = MIDILight(color, rgb: rgb)
        let start: SurfaceClient.State
        switch (screen, phase) {
        case (.home, .idle) where busy: start = .init(Self.action, .off)
        case (.home, .idle): start = .init(Self.action, .available, light: MIDILight(color, dim: true, motion: pending > 0 ? .pulse : .solid, rgb: rgb))
        case (.home, .finishing): start = .init(Self.action, .available, light: MIDILight(color, dim: true, rgb: rgb))
        case (.home, .failed), (.sheet, .failed): start = .init(Self.action, .warning)
        case (.home, .running), (.sheet, _): start = .init(Self.action, .active, light: light)
        case (.panel, _) where transferring && transfer != nil: start = .init(Self.action, .active, light: MIDILight(.green))
        case (.panel, _) where transferring && !busy:
            start = .init(Self.action, .available, light: MIDILight(.green, motion: awaiting ? .pulse : .solid))
        default: start = .init(Self.action, .off)
        }
        let green = stepping && !busy ? SurfaceClient.State(Self.confirm, .available, light: MIDILight(.green))
                                      : SurfaceClient.State(Self.confirm, .off)
        // While it applies, red pauses: it pulses.
        let red = stepping ? SurfaceClient.State(Self.cancel, .available, light: MIDILight(.red, motion: busy ? .pulse : .solid))
                           : SurfaceClient.State(Self.cancel, .off)
        return [start, green, red]
    }

    /// The lasting effects for now; the moments (`burst`, `finish`) are sent by the transitions.
    public var effects: [SurfaceClient.Effect] {
        main + steps
    }

    /// Medium sparks around green and red while a screen waits for them; nothing while it applies or copies.
    var steps: [SurfaceClient.Effect] {
        guard stepping, !busy, !running else { return [] }
        return [SurfaceClient.Effect(id: Self.confirmSparks, kind: .particles, anchor: Self.confirmControl, region: .ring, color: .green, energy: 0.35),
                SurfaceClient.Effect(id: Self.cancelSparks, kind: .particles, anchor: Self.cancelControl, region: .ring, color: .red, energy: 0.2)]
    }

    var main: [SurfaceClient.Effect] {
        switch (screen, phase) {
        case (.home, .running(let fraction)), (.sheet, .running(let fraction)):
            return [SurfaceClient.Effect(id: Self.glow, kind: .glow, anchor: Self.anchor, region: .all,
                                         color: color, rgb: rgb, level: Self.glowLevel(fraction))]
        case (.home, .idle) where !busy && pending > 0:
            return [SurfaceClient.Effect(id: Self.sparks, kind: .particles, anchor: Self.anchor, region: .quadrant,
                                         color: color, rgb: rgb, energy: Self.energy(pending))]
        // The sheet asks for a decision: the sparks gather around the button.
        case (.sheet, .idle):
            return [SurfaceClient.Effect(id: Self.sparks, kind: .converge, anchor: Self.anchor, region: .quadrant,
                                         color: color, rgb: rgb, energy: max(0.25, Self.energy(pending)))]
        case (.panel, _) where transferring:
            if let transfer {
                return [SurfaceClient.Effect(id: Self.glow, kind: .glow, anchor: Self.anchor, region: .all, color: .green,
                                             level: Self.glowLevel(transfer))]
            }
            guard awaiting, !busy else { return [] }
            return [SurfaceClient.Effect(id: Self.sparks, kind: .converge, anchor: Self.anchor, region: .quadrant, color: .green, energy: 0.5)]
        default:
            return []
        }
    }

    public static func burstEffect(_ cycle: CatchupCycle) -> SurfaceClient.Effect {
        SurfaceClient.Effect(id: burst, kind: .burst, anchor: anchor, region: .all, color: cycle.color, rgb: cycle.rgb, once: true)
    }

    public static func finishEffect(_ cycle: CatchupCycle) -> SurfaceClient.Effect {
        SurfaceClient.Effect(id: done, kind: .finish, anchor: anchor, region: .all, color: cycle.color, rgb: cycle.rgb, once: true)
    }

    /// The closest of the nine named colors (map §2) to an exact one, by hue; grays are white.
    public static func nearest(_ rgb: MIDILight.RGB) -> MIDIColor {
        let r = Double(rgb.red) / 255, g = Double(rgb.green) / 255, b = Double(rgb.blue) / 255
        let high = max(r, g, b), low = min(r, g, b), chroma = high - low
        guard high > 0, chroma / high >= 0.25 else { return .white }
        var hue: Double
        if high == r { hue = (g - b) / chroma } else if high == g { hue = (b - r) / chroma + 2 } else { hue = (r - g) / chroma + 4 }
        hue = (hue * 60).truncatingRemainder(dividingBy: 360)
        if hue < 0 { hue += 360 }
        let named: [(Double, MIDIColor)] = [(0, .red), (30, .orange), (60, .yellow), (120, .green), (180, .cyan),
                                            (230, .blue), (275, .purple), (320, .pink), (360, .red)]
        return named.min { abs($0.0 - hue) < abs($1.0 - hue) }!.1
    }
}

/// nüün on the controller: the factory map, the surface client and the cycle. Without an agent (direct mode,
/// surface §1) it opens the controller itself and shows only the buttons: effects are the agent's.
@MainActor
public final class CatchupSurface {
    public static let app = "nuun"
    public enum Step: Sendable { case primary, secondary }

    public private(set) var cycle = CatchupCycle()
    public private(set) var mode: SurfaceClient.Mode?
    public private(set) var problem: String?
    /// The map file is on (the person can turn it off in «Controladores»).
    public private(set) var enabled = false

    /// `catchup.start` at Inicio: open «Poner al día» in front, as the app's button does.
    public var onOpen: (() -> Void)?
    /// Green or red, on a screen that has steps.
    public var onStep: ((Step) -> Void)?
    public var onChange: (() -> Void)?

    public let mapFile: URL?
    /// `log show --predicate 'subsystem == "app.nu9ve.media" AND category == "controller"'`: what arrives and what nüün does.
    private let log = Logger(subsystem: "app.nu9ve.media", category: "controller")
    private let agentFolder: URL?
    private let profiles: [MIDIProfile]
    private let failureHold: Duration, finishHold: Duration
    /// False in tests: direct mode never opens CoreMIDI, so no real controller is touched.
    private let opensMIDI: Bool
    private var client: SurfaceClient?
    private var timer: Task<Void, Never>?
    // Direct mode.
    private var connection: MIDIConnection?
    private var board: MIDILightBoard?
    private var reader = MIDIReader(profile: nil)
    private var map = MIDIMapFile()

    /// `controllers` is surface §6's folder (`SurfaceMaps.folder`); nüün writes only `_/nuun.json` in it.
    public init(agentFolder: URL?, controllers: URL?, profiles: [MIDIProfile] = MIDIProfile.bundled(),
                failureHold: Duration = .milliseconds(1500), finishHold: Duration = .milliseconds(1800),
                opensMIDI: Bool = true) {
        self.agentFolder = agentFolder; self.profiles = profiles; self.opensMIDI = opensMIDI
        self.failureHold = failureHold; self.finishHold = finishHold
        mapFile = controllers?.appendingPathComponent("_/\(Self.app).json")
    }

    static let factoryMappings: [(control: String, action: String)] = [
        (CatchupCycle.anchor, CatchupCycle.action), (CatchupCycle.confirmControl, CatchupCycle.confirm),
        (CatchupCycle.cancelControl, CatchupCycle.cancel),
    ]

    /// The factory map: the three actions on the Launchpad Pro, on.
    public static func factoryMap() -> MIDIMapFile {
        MIDIMapFile(enabled: true, devices: [MIDIDeviceMap(match: "Launchpad Pro", profile: "novation-launchpad-pro",
                                                            mappings: factoryMappings.map { MIDIMapping(.control($0.control), action: $0.action) })])
    }

    /// A map from before green and red gets them, only where the action is unmapped and the control is free: the
    /// person's own mappings are never moved. True if something was added.
    public static func addMissing(_ file: inout MIDIMapFile) -> Bool {
        var changed = false
        for index in file.devices.indices where file.devices[index].profile == "novation-launchpad-pro" {
            for (control, action) in factoryMappings {
                let device = file.devices[index]
                guard device.mappings(action: action).isEmpty, !device.mappings.contains(where: { $0.control == control }) else { continue }
                file.devices[index].mappings.append(MIDIMapping(.control(control), action: action))
                changed = true
            }
        }
        return changed
    }

    public static func catalog(_ color: MIDIColor) -> [SurfaceClient.Item] {
        [SurfaceClient.Item(id: CatchupCycle.action, title: "Poner al día o transferir", group: "Inicio", color: color),
         SurfaceClient.Item(id: CatchupCycle.confirm, title: "Siguiente paso", group: "Pantalla", color: .green),
         SurfaceClient.Item(id: CatchupCycle.cancel, title: "Atrás o pausar", group: "Pantalla", color: .red)]
    }

    /// Reads the map (writing the factory one the first time) and connects if it is on. A map that does not
    /// read is kept and never rewritten.
    public func start() {
        loadMap()
        if enabled { engage() }
    }

    public func stop() {
        timer?.cancel(); timer = nil
        client?.stop(); client = nil
        closeDirect()
        mode = nil
    }

    /// On quit: everything off and every effect stopped first, a moment for the agent to draw that (its frames end
    /// when the last effect goes), then `bye`. An agent 0.5.0 that loses its last app closes the device at once and
    /// would leave the last frame lit (reported to the core, 2026-11-30). `then` runs when it is safe to quit.
    public func leave(after delay: Duration = .milliseconds(350), then: @escaping @MainActor () -> Void) {
        timer?.cancel(); timer = nil
        guard let client, mode == .agent else { stop(); then(); return }
        log.info("se despide: luces apagadas y efectos fuera antes del bye")
        client.update(cycle.states.map { SurfaceClient.State($0.action, argument: $0.argument, .off) })
        client.stopAllEffects()
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: delay)
            self?.stop()
            then()
        }
    }

    /// Turns nüün's map on or off (its own file only, surface §6).
    public func setEnabled(_ on: Bool) {
        guard on != enabled, mapFile != nil, problem == nil else { return }
        map.enabled = on
        guard write() else { return }
        enabled = on
        if on { engage() } else { stop() }
        onChange?()
    }

    /// Call when nüün comes to the front (surface §5).
    public func focus() { client?.focus() }

    /// nüün's state: the screen in front, what is pending and whether an operation runs.
    /// `compact`, `awaiting` and `transfer` say what the compact ingest shows («Transferir»).
    public func update(screen: CatchupCycle.Screen, pending: Int, busy: Bool,
                       compact: Bool = false, awaiting: Bool = false, transfer: Double? = nil) {
        var next = cycle
        next.screen = screen; next.pending = pending; next.busy = busy
        next.compact = compact; next.awaiting = awaiting; next.transfer = transfer.map { (($0 * 20).rounded() / 20) }
        if next.screen != cycle.screen || next.busy != cycle.busy {
            log.info("pantalla \(String(describing: screen), privacy: .public) · ocupado \(busy) · pendientes \(pending)")
        }
        if next != cycle { cycle = next; apply() }
    }

    public func setColor(_ rgb: MIDILight.RGB) {
        guard rgb != cycle.rgb else { return }
        cycle.rgb = rgb; cycle.color = CatchupCycle.nearest(rgb)
        client?.setCatalog(Self.catalog(cycle.color))
        apply()
    }

    /// A batch of «Poner al día» started (from the sheet or from green).
    public func started() {
        timer?.cancel()
        cycle.phase = .running(0)
        apply()
        if cycle.screen == .home || cycle.screen == .sheet { client?.effect(CatchupCycle.burstEffect(cycle)) }
    }

    /// The running batch's progress (0–1).
    public func progress(_ fraction: Double) {
        guard cycle.running else { return }
        cycle.phase = .running(fraction)
        apply()
    }

    /// The batch ended.
    public func finished(success: Bool) {
        guard cycle.running else { return }
        timer?.cancel()
        if success {
            cycle.phase = .finishing
            apply()
            if cycle.screen == .home || cycle.screen == .sheet { client?.effect(CatchupCycle.finishEffect(cycle)) }
            hold(finishHold)
        } else {
            cycle.phase = .failed
            client?.stopAllEffects()
            apply()
            hold(failureHold)
        }
    }

    /// A press from the agent or, in direct mode, from the controller.
    public func press(_ action: String) {
        log.info("pulsación \(action, privacy: .public) · pantalla \(String(describing: self.cycle.screen), privacy: .public) · fase \(String(describing: self.cycle.phase), privacy: .public) · ocupado \(self.cycle.busy)")
        switch action {
        case CatchupCycle.action:
            // «Transferir» in the compact ingest: the same step as green.
            if cycle.transferring { if !cycle.busy { onStep?(.primary) }; return }
            guard cycle.screen == .home, !cycle.busy, cycle.phase == .idle else { return }
            onOpen?()
        case CatchupCycle.confirm:
            guard cycle.stepping, !cycle.busy else { return }
            client?.effect(SurfaceClient.Effect(id: CatchupCycle.pressed, kind: .burst, anchor: CatchupCycle.confirmControl,
                                                region: .all, color: .green, once: true))
            onStep?(.primary)
        case CatchupCycle.cancel:
            guard cycle.stepping else { return }
            client?.effect(SurfaceClient.Effect(id: CatchupCycle.pressed, kind: .burst, anchor: CatchupCycle.cancelControl,
                                                region: .all, color: .red, once: true))
            onStep?(.secondary)
        default:
            break
        }
    }

    private func hold(_ duration: Duration) {
        timer?.cancel()
        timer = Task { [weak self] in
            try? await Task.sleep(for: duration)
            guard !Task.isCancelled, let self else { return }
            self.backToIdle()
        }
    }

    private func backToIdle() {
        guard cycle.phase == .finishing || cycle.phase == .failed else { return }
        timer?.cancel(); timer = nil
        cycle.phase = .idle
        apply()
    }

    /// Sends the lights and the lasting effects; the client sends only what changed.
    private func apply() {
        if let client {
            client.update(cycle.states)
            let wanted = cycle.effects
            for effect in client.effects where CatchupCycle.steady.contains(effect.id) && !wanted.contains(where: { $0.id == effect.id }) {
                client.stopEffect(effect.id)
            }
            for effect in wanted { client.effect(effect) }
        }
        paintDirect()
        onChange?()
    }

    // MARK: map and client

    @discardableResult
    private func write() -> Bool {
        guard let mapFile else { return false }
        do {
            try FileManager.default.createDirectory(at: mapFile.deletingLastPathComponent(), withIntermediateDirectories: true)
            try map.encoded().write(to: mapFile, options: .atomic)
            return true
        } catch { problem = error.localizedDescription; return false }
    }

    private func loadMap() {
        problem = nil
        guard let mapFile else { enabled = false; return }
        if let data = try? Data(contentsOf: mapFile) {
            do { map = try MIDIMapFile.decode(data) } catch {
                problem = "No se pudo leer \(mapFile.lastPathComponent); se conserva y no se escribe."
                enabled = false
                return
            }
            if Self.addMissing(&map) { write() }
        } else {
            map = Self.factoryMap()
            write()
        }
        enabled = map.enabled && !map.devices.isEmpty
    }

    private func engage() {
        guard client == nil else { return }
        guard let agentFolder else { modeChanged(.direct); return }
        let client = SurfaceClient(app: Self.app, profileID: nil, catalog: Self.catalog(cycle.color), states: cycle.states,
                                   agentFolder: agentFolder)
        client.onMode = { [weak self] mode in self?.modeChanged(mode) }
        client.onAction = { [weak self] action in self?.press(action.action) }
        client.onPage = { [weak self] device, has in self?.log.info("página \(device, privacy: .public): \(has)") }
        client.onDevices = { [weak self] devices in
            self?.log.info("aparatos: \(devices.map { "\($0.port) modo \($0.modeOK)" }.joined(separator: ", "), privacy: .public)")
        }
        client.onEffectDone = { [weak self] id in
            if id == CatchupCycle.done { self?.backToIdle() }
        }
        self.client = client
        for effect in cycle.effects { client.effect(effect) }
        client.start()
    }

    private func modeChanged(_ next: SurfaceClient.Mode) {
        log.info("superficie: \(String(describing: next), privacy: .public)")
        mode = next
        switch next {
        case .agent: closeDirect()       // let go before the agent opens it (surface §1)
        case .waiting: break
        case .direct: openDirect()
        }
        onChange?()
    }

    // MARK: direct mode: the buttons only

    private func openDirect() {
        guard opensMIDI, connection == nil, enabled else { return }
        let connection = MIDIConnection(name: "nüün")
        connection.choose = { [weak self] names in
            guard let self else { return nil }
            for device in self.map.devices { if let name = names.first(where: device.matches) { return name } }
            return nil
        }
        connection.onChange = { [weak self] port in self?.directPort(port) }
        connection.onMessage = { [weak self] message, ms in self?.directMessage(message, ms) }
        self.connection = connection
        connection.open()
        if !connection.isOpen { self.connection = nil }
    }

    private func directPort(_ port: MIDIConnection.Port?) {
        guard let port, let device = map.device(port: port.name) else { board = nil; reader = MIDIReader(profile: nil); return }
        let profile = device.profile.flatMap { id in profiles.first { $0.id == id } } ?? profiles.first { $0.matches(port: port.name) }
        reader = MIDIReader(profile: profile)
        board = profile.map(MIDILightBoard.init)
        if var board { connection?.send(board.forget()); self.board = board }
        paintDirect()
    }

    private func directMessage(_ message: MIDIMessage, _ ms: UInt64) {
        guard let port = connection?.port, let device = map.device(port: port.name) else { return }
        for reading in reader.read(message, atMS: ms) where reading.gesture == .press {
            if let action = device.mapping(for: reading.key, profile: reader.profile)?.action { press(action) }
        }
    }

    private func paintDirect() {
        guard var board, let port = connection?.port, let device = map.device(port: port.name) else { return }
        let colors: [String: MIDIColor] = [CatchupCycle.action: cycle.color, CatchupCycle.confirm: .green, CatchupCycle.cancel: .red]
        var lights: [String: MIDILight] = [:]
        for state in cycle.states {
            let light = state.state == .off ? MIDILight.off : state.light ?? MIDILight.forState(state.state, color: colors[state.action] ?? .white)
            for mapping in device.mappings(action: state.action) {
                if case .control(let id)? = mapping.target { lights[id] = light }
            }
        }
        connection?.send(board.update(lights))
        self.board = board
    }

    private func closeDirect() {
        if var board { connection?.send(board.darken()); self.board = board }
        connection?.close()
        connection = nil; board = nil
    }
}
