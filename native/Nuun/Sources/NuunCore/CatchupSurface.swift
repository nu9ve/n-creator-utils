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
// the screen did not show. In compact ingest the upper pad shows transfer progress while copying; the lower
// green pad is the only advance control and dims when it can only draw attention to a missing input.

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
        /// Luces expanded over Inicio, with only the light controls and Back.
        case lights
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
    public static let resize = "nuun.window.resize", previousSources = "nuun.sources.previous", nextSources = "nuun.sources.next"
    public static let previewUp = "nuun.previews.up", previewDown = "nuun.previews.down"
    static let scrollActions: Set<String> = [previousSources, nextSources, previewUp, previewDown]
    public enum ResultAction: String, CaseIterable, Sendable {
        case eject = "nuun.result.eject", library = "nuun.result.library", activity = "nuun.result.activity"
        case home = "nuun.result.home", newIngest = "nuun.result.new"
        var color: MIDIColor {
            switch self {
            case .eject: .red
            case .library, .activity: .blue
            case .home, .newIngest: .green
            }
        }
    }
    public var resultVisible = false
    public var canEject = false
    public static let sourceSlots = (1...6).map { "nuun.source.\($0)" }
    public var sources: [String] = []
    public var selectedSource = ""
    public var sourcePage = 0
    public var canResize = false
    public var scrollEdges: Set<Int> = []
    public var previewEdges: Set<Int> = []
    public var previewsVisible = false
    public var shownSources: [String] {
        Array(sources.dropFirst(sourcePage * Self.sourceSlots.count).prefix(Self.sourceSlots.count))
    }
    public var hasNextSources: Bool { (sourcePage + 1) * Self.sourceSlots.count < sources.count }

    /// «Poner al día» on the pads (decided by the user, 2026-12-04): while its review is on screen, each pending row is
    /// a pad of rows 3 to 6, in the list's order, colored by its kind; bright when checked, dim when not, dim red when
    /// blocked. A press checks or unchecks it. `pad-2-7` and `pad-2-8` page past 32.
    public struct PendingPad: Equatable, Sendable {
        public var id: String
        public var color: MIDIColor
        public var checked: Bool
        public var blocked: Bool
        public init(id: String, color: MIDIColor, checked: Bool, blocked: Bool = false) {
            self.id = id; self.color = color; self.checked = checked; self.blocked = blocked
        }
    }
    public static let pendingSlots = (1...32).map { "nuun.pending.\($0)" }
    /// Slot `i` is the pad at row `3 + i / 8`, column `1 + i % 8`.
    public static let pendingControls = (0..<32).map { "pad-\(3 + $0 / 8)-\(1 + $0 % 8)" }
    public var pendingPads: [PendingPad] = []
    public var pendingPage = 0
    /// A blocked pad that was pressed flashes amber for a moment.
    public var warnedPad: String?
    /// At Inicio (its «Poner al día» list) and on the review (decided by the user, 2026-12-04).
    public var padsVisible: Bool { (screen == .panel || screen == .home) && !pendingPads.isEmpty }
    public var shownPads: [PendingPad] {
        Array(pendingPads.dropFirst(pendingPage * Self.pendingSlots.count).prefix(Self.pendingSlots.count))
    }
    public var hasNextPads: Bool { (pendingPage + 1) * Self.pendingSlots.count < pendingPads.count }

    /// The slot a press stands for while the pads show: its own action or, on a pad the factory map gives to an action
    /// of another screen (Resultado, the thumbnails), that action.
    static func pendingSlot(_ action: String) -> Int? {
        pendingSlots.firstIndex(of: action) ?? sharedPendingActions[action]
    }

    /// Actions of other screens that sit on the grid in the factory map: on the review they light and act as its pad.
    static let sharedPendingActions: [String: Int] = {
        var out: [String: Int] = [:]
        for (control, action) in CatchupSurface.baseMappings {
            if let index = pendingControls.firstIndex(of: control) { out[action] = index }
        }
        return out
    }()

    func padState(_ index: Int, action: String) -> SurfaceClient.State {
        guard !busy, shownPads.indices.contains(index) else { return .init(action, .off) }
        let pad = shownPads[index]
        if pad.id == warnedPad { return .init(action, .warning, light: MIDILight(.orange, motion: .flash)) }
        if pad.blocked { return .init(action, .available, light: MIDILight(.red, dim: true)) }
        return .init(action, pad.checked ? .active : .available, light: MIDILight(pad.color, dim: !pad.checked))
    }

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
    /// Compact ingest reserves the upper pad for copy progress.
    public var compact = false
    /// The lower green follows the ingest footer.
    public enum Advance: Equatable, Sendable { case off, blocked, ready }
    public var advance: Advance = .ready
    /// The ingest copies, with its progress (0–1); nil when it does not.
    public var transfer: Double?
    public var transferUpward = false
    /// The agent draws `sweep` (0.5.1): «Transferir» copies with bars across the rows instead of the glow.
    public var lines = false

    public init() {}

    /// The compact ingest can show copy progress.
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
    private var stepAdvance: Advance { screen == .panel ? advance : .ready }
    public var canPressPrimary: Bool { stepping && !busy && !running && stepAdvance != .off }

    func canScroll(_ action: String) -> Bool {
        if padsVisible {
            guard !busy else { return false }
            if action == Self.previousSources { return pendingPage > 0 }
            if action == Self.nextSources { return hasNextPads }
            return false
        }
        guard screen == .panel, compact, !busy else { return false }
        switch action {
        case Self.previousSources: return sourcePage > 0 || scrollEdges.contains(-1)
        case Self.nextSources: return hasNextSources || scrollEdges.contains(1)
        case Self.previewUp: return previewsVisible && previewEdges.contains(-1)
        case Self.previewDown: return previewsVisible && previewEdges.contains(1)
        default: return false
        }
    }

    /// The lights of the available actions.
    public var states: [SurfaceClient.State] {
        let light = MIDILight(color, rgb: rgb)
        let start: SurfaceClient.State
        switch (screen, phase) {
        case (.home, .idle) where busy: start = .init(Self.action, .off)
        case (.home, .idle): start = .init(Self.action, .available, light: MIDILight(color, dim: true, motion: pending > 0 ? .pulse : .solid, rgb: rgb))
        case (.home, .finishing): start = .init(Self.action, .available, light: MIDILight(color, dim: true, rgb: rgb))
        case (.home, .failed): start = .init(Self.action, .warning)
        case (.home, .running): start = .init(Self.action, .active, light: light)
        case (.panel, _) where transferring && transfer != nil: start = .init(Self.action, .active, light: MIDILight(.green))
        case (.panel, _) where resultVisible && !busy: start = .init(Self.action, .available, light: MIDILight(.green))
        default: start = .init(Self.action, .off)
        }
        let green: SurfaceClient.State
        if screen == .sheet && phase == .failed { green = .init(Self.confirm, .warning) }
        else if canPressPrimary { green = .init(Self.confirm, .available, light: MIDILight(.green, dim: stepAdvance == .blocked)) }
        else { green = .init(Self.confirm, .off) }
        // While it applies, red pauses: it pulses.
        // At Inicio, red closes the compact window or hides nüün (asked by the user, 2026-12-04): dim, as it waits.
        let red = stepping && !(resultVisible && busy) ? SurfaceClient.State(Self.cancel, .available, light: MIDILight(.red, motion: busy ? .pulse : .solid))
            : canDismiss ? SurfaceClient.State(Self.cancel, .available, light: MIDILight(.red, dim: true))
            : SurfaceClient.State(Self.cancel, .off)
        let resize = canResize && !busy
            ? SurfaceClient.State(Self.resize, .available, light: MIDILight(color, dim: true, rgb: rgb))
            : SurfaceClient.State(Self.resize, .off)
        let navigation = zip([Self.previousSources, Self.nextSources], [sourcePage > 0 || scrollEdges.contains(-1), hasNextSources || scrollEdges.contains(1)]).map { action, available in
            guard !sources.isEmpty, !busy else { return SurfaceClient.State(action, .off) }
            return SurfaceClient.State(action, .available, light: MIDILight(color, dim: !available, rgb: rgb))
        }
        let cards = Self.sourceSlots.enumerated().map { index, action in
            guard !busy, shownSources.indices.contains(index) else { return SurfaceClient.State(action, .off) }
            let selected = shownSources[index] == selectedSource
            return SurfaceClient.State(action, selected ? .active : .available, light: MIDILight(selected ? .white : .blue))
        }
        let previewNavigation = zip([Self.previewUp, Self.previewDown], [-1, 1]).map { action, direction in
            guard previewsVisible && !busy else { return SurfaceClient.State(action, .off) }
            return SurfaceClient.State(action, .available, light: MIDILight(color, dim: !previewEdges.contains(direction), rgb: rgb))
        }
        let result = ResultAction.allCases.filter { $0 != .newIngest }.map { action in
            guard resultVisible, !busy, action != .eject || canEject else { return SurfaceClient.State(action.rawValue, .off) }
            return SurfaceClient.State(action.rawValue, .available, light: MIDILight(action.color))
        }
        let all = [start, green, red, resize] + navigation + cards + previewNavigation + result
        guard padsVisible else {
            return all + Self.pendingSlots.map { SurfaceClient.State($0, .off) }
        }
        // The review's pads: their own slots, the actions that share their pads, and paging on the sources' arrows.
        let paging: [String: Bool] = [Self.previousSources: pendingPage > 0, Self.nextSources: hasNextPads]
        let several = pendingPads.count > Self.pendingSlots.count
        let replaced = all.map { state -> SurfaceClient.State in
            if let index = Self.sharedPendingActions[state.action] { return padState(index, action: state.action) }
            if let more = paging[state.action] {
                return several && !busy ? .init(state.action, .available, light: MIDILight(color, dim: !more, rgb: rgb)) : .init(state.action, .off)
            }
            return state
        }
        return replaced + Self.pendingSlots.enumerated().map { padState($0.offset, action: $0.element) }
    }

    /// At Inicio, with nothing running: red can close the window.
    public var canDismiss: Bool { (screen == .home || screen == .lights) && !busy && phase == .idle }

    /// The lasting effects for now; the moments (`burst`, `finish`) are sent by the transitions.
    public var effects: [SurfaceClient.Effect] {
        main + steps
    }

    /// Medium sparks around green and red while a screen waits for them; nothing while it applies or copies.
    var steps: [SurfaceClient.Effect] {
        guard stepping, !busy, !running else { return [] }
        let cancel = SurfaceClient.Effect(id: Self.cancelSparks, kind: .particles, anchor: Self.cancelControl, region: .ring, color: .red, energy: 0.2)
        guard stepAdvance == .ready else { return [cancel] }
        return [SurfaceClient.Effect(id: Self.confirmSparks, kind: .particles, anchor: Self.confirmControl, region: .ring, color: .green, energy: 0.35), cancel]
    }

    var main: [SurfaceClient.Effect] {
        switch (screen, phase) {
        case (.home, .running(let fraction)), (.sheet, .running(let fraction)):
            return [SurfaceClient.Effect(id: Self.glow, kind: .glow, anchor: screen == .sheet ? Self.confirmControl : Self.anchor, region: .all,
                                         color: color, rgb: rgb, level: Self.glowLevel(fraction))]
        case (.home, .idle) where !busy && pending > 0:
            // With the pending rows on the grid, the sparks only ring the button so the pads read clean.
            return [SurfaceClient.Effect(id: Self.sparks, kind: .particles, anchor: Self.anchor, region: padsVisible ? .ring : .quadrant,
                                         color: color, rgb: rgb, energy: Self.energy(pending))]
        case (.panel, _) where transferring:
            guard let transfer else { return [] }
            // The bars brighten with progress; an agent before 0.5.1 gets the glow.
            return [SurfaceClient.Effect(id: Self.glow, kind: lines ? .sweep : .glow, anchor: transferUpward && lines ? Self.confirmControl : Self.anchor, region: .all, color: .green,
                                         level: lines ? max(0.35, Self.glowLevel(transfer)) : Self.glowLevel(transfer))]
        default:
            return []
        }
    }

    public static func burstEffect(_ cycle: CatchupCycle) -> SurfaceClient.Effect {
        SurfaceClient.Effect(id: burst, kind: .burst, anchor: cycle.screen == .sheet ? confirmControl : anchor, region: .all, color: cycle.color, rgb: cycle.rgb, once: true)
    }

    public static func finishEffect(_ cycle: CatchupCycle) -> SurfaceClient.Effect {
        SurfaceClient.Effect(id: done, kind: .finish, anchor: cycle.screen == .sheet ? confirmControl : anchor, region: .all, color: cycle.color, rgb: cycle.rgb, once: true)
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
    /// A controller is there to press: the agent has one in its mode, or direct mode opened one.
    public private(set) var hasDevice = false

    /// `catchup.start` at Inicio: open «Poner al día» in front, as the app's button does.
    public var onOpen: (() -> Void)?
    /// Green or red, on a screen that has steps.
    public var onStep: ((Step) -> Void)?
    public var onSource: ((String) -> Void)?
    public var onResize: (() -> Void)?
    public var onScrollSources: ((Int) -> Void)?
    public var onScrollPreviews: ((Int) -> Void)?
    public var onResult: ((CatchupCycle.ResultAction) -> Void)?
    /// A pending row's pad on the review: check or uncheck it.
    public var onPending: ((String) -> Void)?
    /// Red at Inicio.
    public var onDismiss: (() -> Void)?
    public var onLight: ((String?, HomeLightPads.Command) -> Void)?
    public var lightPanel: HomeLightPads.Panel { lights.panel }

    private var lights = HomeLightPads()
    private var lightTargets: [HomeLightPads.Target] = []
    private var lightPresets: [HomeLights.Preset] = []
    private var lightLevelsAvailable = false
    private var lightsAvailable = false
    private var lightDevice: String?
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
    private struct HeldScroll: Equatable {
        let action: String, device: String, control: String
    }
    private var heldScroll: HeldScroll?
    private var scrollTimer: Task<Void, Never>?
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

    static let factoryMappings: [(control: String, action: String)] = baseMappings
        + zip(CatchupCycle.pendingControls, CatchupCycle.pendingSlots).filter { control, _ in
            !baseMappings.contains { $0.control == control }
        }.map { ($0.0, $0.1) }
        + HomeLightPads.rowActions.enumerated().map {
            ("pad-7-\($0.offset + 1)", $0.element)
        }
        + HomeLightPads.levelActions.enumerated().map {
            ("pad-8-\($0.offset + 3)", $0.element)
        }

    nonisolated static let baseMappings: [(control: String, action: String)] = [
        (CatchupCycle.anchor, CatchupCycle.action), (CatchupCycle.confirmControl, CatchupCycle.confirm),
        (CatchupCycle.cancelControl, CatchupCycle.cancel), ("pad-1-1", CatchupCycle.resize),
        ("pad-2-7", CatchupCycle.previousSources), ("pad-2-8", CatchupCycle.nextSources),
    ] + CatchupCycle.sourceSlots.enumerated().map { ("pad-2-\($0.offset + 1)", $0.element) }
      + [("pad-3-8", CatchupCycle.previewUp), ("pad-4-8", CatchupCycle.previewDown),
         ("pad-3-1", CatchupCycle.ResultAction.eject.rawValue), ("pad-3-2", CatchupCycle.ResultAction.library.rawValue),
         ("pad-3-3", CatchupCycle.ResultAction.activity.rawValue), ("pad-3-7", CatchupCycle.ResultAction.home.rawValue)]

    /// The factory map: the three actions on the Launchpad Pro, on.
    public static func factoryMap() -> MIDIMapFile {
        MIDIMapFile(enabled: true, devices: [MIDIDeviceMap(match: "Launchpad Pro", profile: "novation-launchpad-pro",
                                                            mappings: factoryMappings.map { MIDIMapping(.control($0.control), action: $0.action) })])
    }

    /// A map from before green and red gets them, only where the action is unmapped and the control is free: the
    /// person's own mappings are never moved. True if something was added.
    public static func addMissing(_ file: inout MIDIMapFile) -> Bool {
        var changed = false
        let profile = MIDIProfile.bundled().first { $0.id == "novation-launchpad-pro" }
        for index in file.devices.indices where file.devices[index].profile == "novation-launchpad-pro" {
            for (control, action) in factoryMappings {
                let device = file.devices[index]
                let assignedByAddress = profile?.control(control).map {
                    device.mapping(for: $0.key, profile: profile) != nil
                } ?? false
                guard device.mappings(action: action).isEmpty, !assignedByAddress,
                      !device.mappings.contains(where: { $0.control == control }) else { continue }
                file.devices[index].mappings.append(MIDIMapping(.control(control), action: action))
                changed = true
            }
        }
        return changed
    }

    /// The previous factory row put scroll-left at column 1. Preserve rows that were customized.
    static func moveFactorySourceRow(_ file: inout MIDIMapFile) -> Bool {
        let old = [("pad-2-1", CatchupCycle.previousSources), ("pad-2-8", CatchupCycle.nextSources)]
            + CatchupCycle.sourceSlots.enumerated().map { ("pad-2-\($0.offset + 2)", $0.element) }
        var changed = false
        for index in file.devices.indices where file.devices[index].profile == "novation-launchpad-pro" {
            let mappings = file.devices[index].mappings
            let row = mappings.filter { $0.control?.hasPrefix("pad-2-") == true }
            guard row.count == old.count, old.allSatisfy({ control, action in
                row.contains(MIDIMapping(.control(control), action: action))
            }) else { continue }
            file.devices[index].mappings.removeAll { $0.control?.hasPrefix("pad-2-") == true }
            changed = true
        }
        return changed
    }

    /// Move the previous factory preview buttons only when both new controls are free.
    static func moveFactoryPreviewScroll(_ file: inout MIDIMapFile) -> Bool {
        let previous = [MIDIMapping(.control("pad-6-1"), action: CatchupCycle.previewUp),
                        MIDIMapping(.control("pad-7-1"), action: CatchupCycle.previewDown)]
        let next = factoryMappings.filter { $0.action == CatchupCycle.previewUp || $0.action == CatchupCycle.previewDown }
        let profile = MIDIProfile.bundled().first { $0.id == "novation-launchpad-pro" }
        var changed = false
        for index in file.devices.indices where file.devices[index].profile == "novation-launchpad-pro" {
            let device = file.devices[index]
            guard previous.allSatisfy(device.mappings.contains),
                  next.allSatisfy({ control, _ in
                      !device.mappings.contains { $0.control == control }
                          && (profile?.control(control).map { device.mapping(for: $0.key, profile: profile) == nil } ?? true)
                  }) else { continue }
            file.devices[index].mappings.removeAll { previous.contains($0) }
            changed = true
        }
        return changed
    }

    public static func catalog(_ color: MIDIColor) -> [SurfaceClient.Item] {
        [SurfaceClient.Item(id: CatchupCycle.action, title: "Poner al día / Nueva ingesta", group: "Inicio", color: color),
         SurfaceClient.Item(id: CatchupCycle.confirm, title: "Siguiente paso / Terminar", group: "Pantalla", color: .green),
         SurfaceClient.Item(id: CatchupCycle.cancel, title: "Atrás, cerrar o pausar", group: "Pantalla", color: .red),
         SurfaceClient.Item(id: CatchupCycle.resize, title: "Cambiar tamaño de ventana", group: "Pantalla", color: .cyan),
         SurfaceClient.Item(id: CatchupCycle.previousSources, title: "Desplazar fuentes a la izquierda", group: "Ingreso", color: .cyan, momentary: true),
         SurfaceClient.Item(id: CatchupCycle.nextSources, title: "Desplazar fuentes a la derecha", group: "Ingreso", color: .cyan, momentary: true)]
        + CatchupCycle.sourceSlots.enumerated().map {
            SurfaceClient.Item(id: $0.element, title: "Fuente \($0.offset + 1)", group: "Ingreso", color: .blue)
        }
        + [SurfaceClient.Item(id: CatchupCycle.previewUp, title: "Subir miniaturas", group: "Ingreso", color: color, momentary: true),
           SurfaceClient.Item(id: CatchupCycle.previewDown, title: "Bajar miniaturas", group: "Ingreso", color: color, momentary: true),
           SurfaceClient.Item(id: CatchupCycle.ResultAction.eject.rawValue, title: "Expulsar SD", group: "Resultado", color: .red),
           SurfaceClient.Item(id: CatchupCycle.ResultAction.library.rawValue, title: "Abrir biblioteca", group: "Resultado", color: .blue),
           SurfaceClient.Item(id: CatchupCycle.ResultAction.activity.rawValue, title: "Abrir actividad", group: "Resultado", color: .blue),
           SurfaceClient.Item(id: CatchupCycle.ResultAction.home.rawValue, title: "Ir a Inicio", group: "Resultado", color: .green)]
        + CatchupCycle.pendingSlots.enumerated().map {
            SurfaceClient.Item(id: $0.element, title: "Pendiente \($0.offset + 1)", group: "Poner al día", color: .white)
        }
        + HomeLightPads.slots.enumerated().map {
            SurfaceClient.Item(id: $0.element, title: "Opción de luz \($0.offset + 1)", group: "Luces", color: .white)
        }
        + [SurfaceClient.Item(id: HomeLightPads.previous, title: "Luces: página anterior", group: "Luces", color: .cyan),
           SurfaceClient.Item(id: HomeLightPads.next, title: "Luces: página siguiente", group: "Luces", color: .cyan)]
        + zip(HomeLightPads.levelActions, HomeLightPads.levels).map { action, value in
            SurfaceClient.Item(id: action, title: "Todas las luces · \(value) %", group: "Luces", color: value == 0 ? .red : .white)
        }
    }

    /// Reads the map (writing the factory one the first time) and connects if it is on. A map that does not
    /// read is kept and never rewritten.
    public func start() {
        loadMap()
        if enabled { engage() }
    }

    public func stop() {
        stopScroll()
        timer?.cancel(); timer = nil
        client?.stop(); client = nil
        closeDirect()
        mode = nil
        refreshLightPads()
    }

    /// On quit: `SurfaceClient.leave` (core, prácticas §7): everything off, effects stopped, a moment for the agent
    /// to draw that, then `bye`. In direct mode the buttons go dark. `then` runs when it is safe to quit.
    public func leave(after delay: Duration = SurfaceClient.leaveDelay, then: @escaping @MainActor () -> Void) {
        stopScroll()
        timer?.cancel(); timer = nil
        guard let client else { stop(); then(); return }
        log.info("se despide: SurfaceClient.leave")
        client.leave(after: delay) { [weak self] in
            self?.client = nil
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

    /// Call when nüün comes to the front with a window (surface §5). It also ends `hidden`.
    public func focus() {
        hidden = false
        client?.focus()
    }

    /// Surface §7.1 (agent 0.9.0, the person's decision of 2026-12-14): nüün has no window open and stays in the menu
    /// bar (`true`), or opened one (`false`). While hidden the agent gives the page to another app or to the suite
    /// page; nüün stays connected, with its zones and «Poner al día». Kept across reconnections: a new client says
    /// it in its `hello`.
    public private(set) var hidden = false

    public func setHidden(_ next: Bool) {
        guard next != hidden else { return }
        hidden = next
        client?.setHidden(next)
        log.info("escondida: \(next)")
    }

    /// nüün's state: the screen in front, what is pending and whether an operation runs.
    /// `advance` and `transfer` describe the ingest footer and the copy progress.
    public func update(screen: CatchupCycle.Screen, pending: Int, busy: Bool,
                       compact: Bool = false, advance: CatchupCycle.Advance = .ready, transfer: Double? = nil,
                       sources: [String] = [], selectedSource: String = "", canResize: Bool = false, scrollEdges: Set<Int> = [],
                       previewsVisible: Bool = false, previewEdges: Set<Int> = [],
                       resultVisible: Bool = false, canEject: Bool = false, transferUpward: Bool = false,
                       pendingPads: [CatchupCycle.PendingPad] = [],
                       lightTargets: [HomeLightPads.Target] = [], lightPresets: [HomeLights.Preset] = [], lightLevelsAvailable: Bool = false, lightsAvailable: Bool = false) {
        var next = cycle
        next.pendingPads = screen == .panel || screen == .home ? pendingPads : []
        next.pendingPage = min(next.pendingPage, max(0, next.pendingPads.count - 1) / CatchupCycle.pendingSlots.count)
        next.screen = screen; next.pending = pending; next.busy = busy
        next.compact = compact; next.advance = advance; next.transfer = transfer.map { (($0 * 20).rounded() / 20) }
        next.resultVisible = screen == .panel && resultVisible; next.canEject = canEject
        next.transferUpward = transferUpward
        next.sources = compact && screen == .panel ? sources : []
        next.selectedSource = selectedSource; next.canResize = canResize
        next.scrollEdges = next.sources.isEmpty ? [] : scrollEdges
        next.previewsVisible = screen == .panel && compact && previewsVisible
        next.previewEdges = next.previewsVisible ? previewEdges : []
        next.sourcePage = min(next.sourcePage, max(0, next.sources.count - 1) / CatchupCycle.sourceSlots.count)
        if selectedSource != cycle.selectedSource, let index = next.sources.firstIndex(of: selectedSource) {
            next.sourcePage = index / CatchupCycle.sourceSlots.count
        }
        if next.screen != cycle.screen || next.busy != cycle.busy {
            log.info("pantalla \(String(describing: screen), privacy: .public) · ocupado \(busy) · pendientes \(pending)")
        }
        let changed = next != cycle || self.lightTargets != lightTargets || self.lightPresets != lightPresets
            || self.lightLevelsAvailable != lightLevelsAvailable || self.lightsAvailable != lightsAvailable
        cycle = next
        self.lightTargets = lightTargets
        self.lightPresets = lightPresets
        self.lightLevelsAvailable = lightLevelsAvailable
        self.lightsAvailable = lightsAvailable
        if changed { apply() }
    }

    public func setColor(_ rgb: MIDILight.RGB) {
        guard rgb != cycle.rgb else { return }
        cycle.rgb = rgb; cycle.color = MIDIColor.nearest(rgb)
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
        if cycle.padsVisible, let slot = CatchupCycle.pendingSlot(action) {
            pressPad(slot)
            return
        }
        if cycle.padsVisible, action == CatchupCycle.previousSources || action == CatchupCycle.nextSources {
            guard !cycle.busy else { return }
            if action == CatchupCycle.previousSources && cycle.pendingPage > 0 { cycle.pendingPage -= 1; apply() }
            else if action == CatchupCycle.nextSources && cycle.hasNextPads { cycle.pendingPage += 1; apply() }
            return
        }
        switch action {
        case CatchupCycle.action:
            if cycle.resultVisible && !cycle.busy { onResult?(.newIngest) }
            else if cycle.screen == .home, !cycle.busy, cycle.phase == .idle { onOpen?() }
        case CatchupCycle.confirm:
            guard cycle.canPressPrimary else { return }
            if cycle.screen != .panel || cycle.advance == .ready {
                client?.effect(SurfaceClient.Effect(id: CatchupCycle.pressed, kind: .burst, anchor: CatchupCycle.confirmControl,
                                                    region: .all, color: .green, once: true))
            }
            onStep?(.primary)
        case CatchupCycle.cancel:
            if cycle.canDismiss {
                client?.effect(SurfaceClient.Effect(id: CatchupCycle.pressed, kind: .burst, anchor: CatchupCycle.cancelControl,
                                                    region: .all, color: .red, once: true))
                onDismiss?()
                return
            }
            guard cycle.stepping, !(cycle.resultVisible && cycle.busy) else { return }
            client?.effect(SurfaceClient.Effect(id: CatchupCycle.pressed, kind: .burst, anchor: CatchupCycle.cancelControl,
                                                region: .all, color: .red, once: true))
            onStep?(.secondary)
        case CatchupCycle.resize:
            if cycle.canResize && !cycle.busy { onResize?() }
        case CatchupCycle.previewUp, CatchupCycle.previewDown:
            let direction = action == CatchupCycle.previewUp ? -1 : 1
            if !cycle.busy && cycle.previewsVisible && cycle.previewEdges.contains(direction) {
                onScrollPreviews?(direction)
            }
        case CatchupCycle.previousSources, CatchupCycle.nextSources:
            guard !cycle.busy else { return }
            if action == CatchupCycle.previousSources && cycle.sourcePage > 0 { cycle.sourcePage -= 1 }
            else if action == CatchupCycle.nextSources && cycle.hasNextSources { cycle.sourcePage += 1 }
            else {
                let direction = action == CatchupCycle.previousSources ? -1 : 1
                if cycle.scrollEdges.contains(direction) { onScrollSources?(direction) }
                return
            }
            apply()
        default:
            if let result = CatchupCycle.ResultAction(rawValue: action), result != .newIngest {
                if cycle.resultVisible && !cycle.busy && (result != .eject || cycle.canEject) { onResult?(result) }
                return
            }
            guard !cycle.busy, let slot = CatchupCycle.sourceSlots.firstIndex(of: action),
                  cycle.shownSources.indices.contains(slot) else { return }
            onSource?(cycle.shownSources[slot])
        }
    }

    /// Used by the on-screen labels and the agent. A device losing the page cannot commit an old selection.
    public func pressLightPad(_ action: String) {
        guard lightDevice != nil else { return }
        if action == CatchupCycle.cancel {
            lights.back()
            apply()
        } else if lights.panel.buttons.contains(where: { $0.id == action }) {
            let change = lights.press(action)
            apply()
            if let change { onLight?(change.target, change.command) }
        }
    }

    private func refreshLightPads() {
        guard enabled, cycle.screen == .home || cycle.screen == .lights,
              cycle.phase == .idle, !cycle.busy, lightsAvailable,
              let client, mode == .agent,
              let device = client.devices.first(where: { $0.modeOK && client.pages.contains($0.device)
                  && map.device(port: $0.port)?.profile == "novation-launchpad-pro" }),
              let deviceMap = map.device(port: device.port) else {
            lightDevice = nil
            lights = HomeLightPads()
            return
        }
        if lightDevice != device.device { lights = HomeLightPads() }
        lightDevice = device.device
        let profile = profiles.first { $0.id == deviceMap.profile }
        let actions = HomeLightPads.actions + [CatchupCycle.cancel]
        var controls = actions.reduce(into: [String: String]()) { result, action in
            guard let mapping = deviceMap.mappings(action: action).first,
                  let control = mapping.control ?? mapping.key.flatMap({ profile?.control(key: $0.key)?.id }) else { return }
            result[action] = control
        }
        if let profile {
            for control in CatchupCycle.pendingControls {
                guard let key = profile.control(control)?.key, let mapping = deviceMap.mapping(for: key, profile: profile),
                      CatchupCycle.pendingSlot(mapping.action) != nil, controls[mapping.action] == nil else { continue }
                controls[mapping.action] = control
            }
        }
        lights.update(lightTargets, controls: controls, presets: lightPresets, levelsAvailable: lightLevelsAvailable)
    }

    private var warnTimer: Task<Void, Never>?

    /// A pad of the review: checks or unchecks its row; a blocked one flashes amber and changes nothing.
    private func pressPad(_ slot: Int) {
        guard !cycle.busy, cycle.shownPads.indices.contains(slot) else { return }
        let pad = cycle.shownPads[slot]
        guard pad.blocked else { onPending?(pad.id); return }
        cycle.warnedPad = pad.id
        apply()
        warnTimer?.cancel()
        warnTimer = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(700))
            guard !Task.isCancelled, let self, self.cycle.warnedPad == pad.id else { return }
            self.cycle.warnedPad = nil
            self.apply()
        }
    }

    /// Older agents send no value, so the same pad still works as a single press.
    func control(_ action: String, value: Double?, device: String, control: String) {
        let lightAction = HomeLightPads.actions.contains(action)
        if lightAction || lights.panel.back {
            if lightDevice == device, value != 0 { pressLightPad(action) }
            return
        }
        guard CatchupCycle.scrollActions.contains(action), let value else { press(action); return }
        let input = HeldScroll(action: action, device: device, control: control)
        if value == 0 {
            if heldScroll == input { stopScroll() }
            return
        }
        guard value == 1, heldScroll != input else { return }
        stopScroll()
        guard cycle.canScroll(action) else { return }
        heldScroll = input
        press(action)
        guard heldScroll == input else { return }
        scrollTimer = Task { [weak self] in
            do {
                try await Task.sleep(for: .milliseconds(300))
                while !Task.isCancelled {
                    guard self?.heldScroll == input, self?.cycle.canScroll(action) == true else { return }
                    self?.press(action)
                    try await Task.sleep(for: .milliseconds(200))
                }
            } catch { return }
        }
    }

    private func stopScroll() {
        scrollTimer?.cancel()
        scrollTimer = nil
        heldScroll = nil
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
        refreshLightPads()
        if let heldScroll, lights.panel.back || !cycle.canScroll(heldScroll.action) { stopScroll() }
        if let client {
            let panel = lights.panel
            let baseStates = panel.back ? cycle.states.map { state -> SurfaceClient.State in
                if state.action == CatchupCycle.cancel { return .init(state.action, .available, light: MIDILight(.red)) }
                if let button = panel.buttons.first(where: { $0.id == state.action }) {
                    return .init(state.action, .available, light: button.light)
                }
                return .init(state.action, .off)
            } : cycle.states
            client.update(baseStates + lights.states)
            let wanted = panel.back ? [] : cycle.effects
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
            let movedSources = Self.moveFactorySourceRow(&map)
            let movedPreviews = Self.moveFactoryPreviewScroll(&map)
            if Self.addMissing(&map) || movedSources || movedPreviews { write() }
        } else {
            map = Self.factoryMap()
            write()
        }
        enabled = map.enabled && !map.devices.isEmpty
    }

    private func engage() {
        guard client == nil else { return }
        guard let agentFolder else { modeChanged(.direct); return }
        let client = SurfaceClient(app: Self.app, profileID: nil, catalog: Self.catalog(cycle.color), states: cycle.states + lights.states,
                                   agentFolder: agentFolder)
        client.onMode = { [weak self] mode in self?.modeChanged(mode) }
        client.onAction = { [weak self] action in
            self?.control(action.action, value: action.value, device: action.device, control: action.control)
        }
        client.onPage = { [weak self] device, has in
            if !has, self?.heldScroll?.device == device { self?.stopScroll() }
            self?.log.info("página \(device, privacy: .public): \(has)")
            self?.apply()
        }
        client.onDevices = { [weak self] devices in
            let present = devices.contains { $0.modeOK }
            self?.hasDevice = present
            if let held = self?.heldScroll, !devices.contains(where: { $0.device == held.device && $0.modeOK }) {
                self?.stopScroll()
            }
            if let self, let client = self.client, self.cycle.lines != client.effectKinds.contains(.sweep) {
                self.cycle.lines = client.effectKinds.contains(.sweep)
            }
            self?.apply()
            self?.log.info("aparatos: \(devices.map { "\($0.port) modo \($0.modeOK)" }.joined(separator: ", "), privacy: .public)")
        }
        client.onEffectDone = { [weak self] id in
            if id == CatchupCycle.done { self?.backToIdle() }
        }
        self.client = client
        for effect in cycle.effects { client.effect(effect) }
        if hidden { client.setHidden(true) }
        client.start()
    }

    private func modeChanged(_ next: SurfaceClient.Mode) {
        log.info("superficie: \(String(describing: next), privacy: .public)")
        if mode != next { stopScroll() }
        mode = next
        switch next {
        case .agent: closeDirect()       // let go before the agent opens it (surface §1)
        case .waiting: break
        case .direct: openDirect()
        }
        apply()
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
        stopScroll()
        guard let port, let device = map.device(port: port.name) else {
            board = nil; reader = MIDIReader(profile: nil); hasDevice = false; onChange?(); return
        }
        let profile = device.profile.flatMap { id in profiles.first { $0.id == id } } ?? profiles.first { $0.matches(port: port.name) }
        reader = MIDIReader(profile: profile)
        board = profile.map(MIDILightBoard.init)
        hasDevice = board != nil
        if var board { connection?.send(board.forget()); self.board = board }
        paintDirect()
    }

    private func directMessage(_ message: MIDIMessage, _ ms: UInt64) {
        guard let port = connection?.port, let device = map.device(port: port.name) else { return }
        for reading in reader.read(message, atMS: ms) {
            guard let action = device.mapping(for: reading.key, profile: reader.profile)?.action else { continue }
            let scroll = CatchupCycle.scrollActions.contains(action)
            if reading.gesture == .press || (scroll && reading.gesture == .release) {
                control(action, value: scroll ? (reading.gesture == .press ? 1 : 0) : nil,
                        device: port.name, control: reading.key.label)
            }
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
