import Foundation
import Nu9veMIDI
import Nu9veSurface

// «Poner al día» on the suite's controller (core docs/surface-effects-next.md §5, phase E2): nüün is a client of
// nu9ve-surface-v1 with one action, `catchup.start`, on `pad-1-8` of the Launchpad Pro, and the effects the agent
// draws around it. The agent owns the device, its clock, the layers and the recording dimming (surface §4.1); the
// agent going away, the device leaving or changing mode are the agent's and SurfaceClient's (§4.2, §7). nüün only
// says what it means now.

/// What the button and the effects mean, as a pure function of nüün's state (proposal §5).
public struct CatchupCycle: Equatable, Sendable {
    public enum Phase: Equatable, Sendable {
        /// Waiting at Inicio.
        case idle
        /// The first press: waiting for the second (surface §3).
        case armed
        /// Confirmed and running, with the action's progress (0–1, `action_progress`).
        case running(Double)
        /// It ended well: the closing animation plays once.
        case finishing
        /// It failed: a short warning, no celebration.
        case failed
    }

    public static let action = "catchup.start"
    /// Decision 1 of the proposal (§6): the button and the top right 4×4 of the grid.
    public static let anchor = "pad-1-8"
    /// Effect ids. `catchup` goes from particles to converge by replacement, so the agent keeps its phase.
    public static let sparks = "catchup", glow = "catchup.glow", burst = "catchup.burst", done = "catchup.done"
    static let steady: Set<String> = [sparks, glow]

    public var phase: Phase = .idle
    /// Inicio is on screen. Away from it the button is off and no effect is on.
    public var onHome = false
    /// Files «Poner al día» would copy now.
    public var pending = 0
    /// Another operation runs: the button cannot start one.
    public var busy = false
    /// The theme's color, and the closest of the nine.
    public var color: MIDIColor = .cyan
    public var rgb: MIDILight.RGB?

    public init() {}

    /// Decision 4 (§6): `min(1, pending / 200)`; nothing pending, no particles.
    public static func energy(_ pending: Int) -> Double { min(1, Double(max(0, pending)) / 200) }

    /// A soft glow that grows with the progress, in steps of 0.05 so a busy record does not resend the effect
    /// on every read (the effect changes when its meaning changes, §3).
    public static func glowLevel(_ fraction: Double) -> Double {
        let level = 0.1 + 0.5 * min(1, max(0, fraction))
        return (level * 20).rounded() / 20
    }

    /// The light of `catchup.start`.
    public var state: SurfaceClient.State {
        guard onHome else { return SurfaceClient.State(Self.action, .off) }
        let dim = MIDILight(color, dim: true, motion: pending > 0 && !busy ? .pulse : .solid, rgb: rgb)
        switch phase {
        case .idle: return busy ? SurfaceClient.State(Self.action, .off) : SurfaceClient.State(Self.action, .available, light: dim)
        // The default warning light: orange, flashing (surface §3).
        case .armed, .failed: return SurfaceClient.State(Self.action, .warning)
        case .running: return SurfaceClient.State(Self.action, .active, light: MIDILight(color, rgb: rgb))
        case .finishing: return SurfaceClient.State(Self.action, .available, light: MIDILight(color, dim: true, rgb: rgb))
        }
    }

    /// The lasting effects for now; the moments (`burst`, `finish`) are sent by the transitions.
    public var effects: [SurfaceClient.Effect] {
        guard onHome else { return [] }
        switch phase {
        case .idle:
            guard !busy, pending > 0 else { return [] }
            return [SurfaceClient.Effect(id: Self.sparks, kind: .particles, anchor: Self.anchor, region: .quadrant,
                                         color: color, rgb: rgb, energy: Self.energy(pending))]
        case .armed:
            return [SurfaceClient.Effect(id: Self.sparks, kind: .converge, anchor: Self.anchor, region: .quadrant,
                                         color: color, rgb: rgb, energy: Self.energy(pending))]
        case .running(let fraction):
            return [SurfaceClient.Effect(id: Self.glow, kind: .glow, anchor: Self.anchor, region: .all,
                                         color: color, rgb: rgb, level: Self.glowLevel(fraction))]
        case .finishing, .failed:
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

/// nüün on the controller: the factory map, the surface client, the confirmation and the cycle. Without an agent
/// (direct mode, surface §1) it opens the controller itself and shows only the button: effects are the agent's.
@MainActor
public final class CatchupSurface {
    public static let app = "nuun"

    public private(set) var cycle = CatchupCycle()
    public private(set) var mode: SurfaceClient.Mode?
    public private(set) var problem: String?
    /// The map file is on (the person can turn it off in «Controladores»).
    public private(set) var enabled = false

    /// The second press: start «Poner al día» without a dialog. True if it started; then nüün calls `progress`
    /// and `finished`.
    public var onConfirm: (() -> Bool)?
    public var onChange: (() -> Void)?

    public let mapFile: URL?
    private let agentFolder: URL?
    private let profiles: [MIDIProfile]
    private let confirmWindow: Duration, failureHold: Duration, finishHold: Duration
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
                confirmWindow: Duration = .seconds(4), failureHold: Duration = .milliseconds(1500),
                finishHold: Duration = .milliseconds(1800), opensMIDI: Bool = true) {
        self.agentFolder = agentFolder; self.profiles = profiles; self.opensMIDI = opensMIDI
        self.confirmWindow = confirmWindow; self.failureHold = failureHold; self.finishHold = finishHold
        mapFile = controllers?.appendingPathComponent("_/\(Self.app).json")
    }

    /// The factory map: `catchup.start` on `pad-1-8` of the Launchpad Pro, on.
    public static func factoryMap() -> MIDIMapFile {
        MIDIMapFile(enabled: true, devices: [MIDIDeviceMap(match: "Launchpad Pro", profile: "novation-launchpad-pro",
                                                            mappings: [MIDIMapping(.control(CatchupCycle.anchor), action: CatchupCycle.action)])])
    }

    public static func catalog(_ color: MIDIColor) -> [SurfaceClient.Item] {
        [SurfaceClient.Item(id: CatchupCycle.action, title: "Poner al día", group: "Inicio", color: color)]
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

    /// Turns nüün's map on or off (its own file only, surface §6).
    public func setEnabled(_ on: Bool) {
        guard on != enabled, let mapFile, problem == nil else { return }
        map.enabled = on
        do {
            try FileManager.default.createDirectory(at: mapFile.deletingLastPathComponent(), withIntermediateDirectories: true)
            try map.encoded().write(to: mapFile, options: .atomic)
        } catch { problem = error.localizedDescription; return }
        enabled = on
        if on { engage() } else { stop() }
        onChange?()
    }

    /// Call when nüün comes to the front (surface §5).
    public func focus() { client?.focus() }

    /// nüün's state: whether Inicio shows, what is pending and whether another operation runs.
    public func update(onHome: Bool, pending: Int, busy: Bool) {
        var next = cycle
        next.onHome = onHome; next.pending = pending; next.busy = busy
        // Leaving Inicio or another operation starting cancels a confirmation that was waiting.
        if next.phase == .armed, !onHome || busy { next.phase = .idle; timer?.cancel() }
        if next != cycle { cycle = next; apply() }
    }

    public func setColor(_ rgb: MIDILight.RGB) {
        guard rgb != cycle.rgb else { return }
        cycle.rgb = rgb; cycle.color = CatchupCycle.nearest(rgb)
        client?.setCatalog(Self.catalog(cycle.color))
        apply()
    }

    /// The running catch-up's progress (0–1).
    public func progress(_ fraction: Double) {
        guard case .running = cycle.phase else { return }
        cycle.phase = .running(fraction)
        apply()
    }

    /// The catch-up the controller started ended.
    public func finished(success: Bool) {
        guard case .running = cycle.phase else { return }
        timer?.cancel()
        if success {
            cycle.phase = .finishing
            apply()
            if cycle.onHome { client?.effect(CatchupCycle.finishEffect(cycle)) }
            hold(finishHold)
        } else {
            cycle.phase = .failed
            client?.stopAllEffects()
            apply()
            hold(failureHold)
        }
    }

    /// A press of `catchup.start`, from the agent or, in direct mode, from the controller.
    public func press() {
        switch cycle.phase {
        case .idle:
            guard cycle.onHome, !cycle.busy, cycle.pending > 0 else { return }
            cycle.phase = .armed
            apply()
            timer?.cancel()
            let window = confirmWindow
            timer = Task { [weak self] in
                try? await Task.sleep(for: window)
                guard !Task.isCancelled, let self, self.cycle.phase == .armed else { return }
                self.cycle.phase = .idle
                self.apply()
            }
        case .armed:
            timer?.cancel()
            // Running before the call, so a catch-up that reports back at once finds its phase.
            cycle.phase = .running(0)
            guard onConfirm?() == true else {
                if case .running = cycle.phase { cycle.phase = .idle; apply() }
                return
            }
            guard case .running = cycle.phase else { return }
            apply()
            if cycle.onHome { client?.effect(CatchupCycle.burstEffect(cycle)) }
        case .running, .finishing, .failed:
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

    /// Sends the button's state and the lasting effects; the client sends only what changed.
    private func apply() {
        if let client {
            client.update([cycle.state])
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

    private func loadMap() {
        problem = nil
        guard let mapFile else { enabled = false; return }
        if let data = try? Data(contentsOf: mapFile) {
            do { map = try MIDIMapFile.decode(data) } catch {
                problem = "No se pudo leer \(mapFile.lastPathComponent); se conserva y no se escribe."
                enabled = false
                return
            }
        } else {
            map = Self.factoryMap()
            do {
                try FileManager.default.createDirectory(at: mapFile.deletingLastPathComponent(), withIntermediateDirectories: true)
                try map.encoded().write(to: mapFile, options: .atomic)
            } catch { problem = error.localizedDescription }
        }
        enabled = map.enabled && !map.devices.isEmpty
    }

    private func engage() {
        guard client == nil else { return }
        guard let agentFolder else { modeChanged(.direct); return }
        let client = SurfaceClient(app: Self.app, profileID: nil, catalog: Self.catalog(cycle.color), states: [cycle.state],
                                   agentFolder: agentFolder)
        client.onMode = { [weak self] mode in self?.modeChanged(mode) }
        client.onAction = { [weak self] action in
            if action.action == CatchupCycle.action { self?.press() }
        }
        client.onEffectDone = { [weak self] id in
            if id == CatchupCycle.done { self?.backToIdle() }
        }
        self.client = client
        for effect in cycle.effects { client.effect(effect) }
        client.start()
    }

    private func modeChanged(_ next: SurfaceClient.Mode) {
        mode = next
        switch next {
        case .agent: closeDirect()       // let go before the agent opens it (surface §1)
        case .waiting: break
        case .direct: openDirect()
        }
        onChange?()
    }

    // MARK: direct mode: the button only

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
            if device.mapping(for: reading.key, profile: reader.profile)?.action == CatchupCycle.action { press() }
        }
    }

    private func paintDirect() {
        guard var board, let port = connection?.port, let device = map.device(port: port.name) else { return }
        let state = cycle.state
        let light = state.light ?? MIDILight.forState(state.state, color: cycle.color)
        var lights: [String: MIDILight] = [:]
        for mapping in device.mappings(action: CatchupCycle.action) {
            if case .control(let id)? = mapping.target { lights[id] = state.state == .off ? .off : light }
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
