import Foundation

// nu9ve-sound-v1 §2, §3, §6 and §7: what a component signal plays, which theme a skin sounds in, the settings and
// when the app stays quiet. The reference is scripts/sound-examples.py; data/sound-examples-v1.json holds its answers.

/// A mix channel (§7): every sound belongs to one, and the settings give each its own volume under the master.
/// The suite's three are `interface`, `alerts` and `notifications`; an app adds its own (`music`, `ambience`).
public struct SoundCategory: RawRepresentable, Hashable, Sendable, Comparable {
    public let rawValue: String

    /// Lowercase letters, digits and `_`, starting with a letter, up to 32: the keys of `mix`.
    public init?(rawValue: String) {
        guard Self.isName(rawValue) else { return nil }
        self.rawValue = rawValue
    }

    private init(known: String) { rawValue = known }

    /// Clicks, tabs, toggles, panels: what answers the hand.
    public static let interface = SoundCategory(known: "interface")
    /// The results of the app's own work: a long job that ends, something that needs attention, a milestone.
    public static let alerts = SoundCategory(known: "alerts")
    /// The theme sound of a system notice (nu9ve-notifications-v1 §7).
    public static let notifications = SoundCategory(known: "notifications")

    public static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }

    static func isName(_ name: String) -> Bool {
        guard let first = name.unicodeScalars.first, ("a"..."z").contains(first), name.unicodeScalars.count <= 32 else {
            return false
        }
        return name.unicodeScalars.allSatisfy { ("a"..."z").contains($0) || ("0"..."9").contains($0) || $0 == "_" }
    }
}

/// What a component reports (§2): the app decides what it sounds like. `direction` follows the movement of a step or
/// a tab; `durationMs` lets a panel sound as long as its animation.
public struct SoundCue: Hashable, Sendable {
    public enum Kind: String, CaseIterable, Sendable {
        case hover, press, select, step, tab, toggleOn, toggleOff, focus, expand, collapse, popupOpen, popupClose
        case link, brand, spaceEntered, worldEntered
        case windowOpen, windowZoom, windowRestore, windowMinimize, windowClose, fullScreenEnter, fullScreenExit
        case formSend, formSignedIn, formFailed, formBlocked
        case undo, drop, jobSucceeded, jobFailed, attention, arrived, milestone, startup
    }

    public var kind: Kind
    public var direction: Int
    public var durationMs: Double?

    public init(_ kind: Kind, direction: Int = 0, durationMs: Double? = nil) {
        self.kind = kind
        self.direction = direction
        self.durationMs = durationMs
    }

    /// The gesture it plays, its mix channel and its level over the gesture's (a `select` is a lighter press).
    public var gesture: SoundGesture { Self.table[kind]!.gesture }
    public var category: SoundCategory { Self.table[kind]!.category }
    public var level: Double { Self.table[kind]!.level }

    /// What still sounds with the app in the background (§6): the end of a long job.
    public var soundsInBackground: Bool { kind == .jobSucceeded || kind == .jobFailed }

    private static let table: [Kind: (gesture: SoundGesture, category: SoundCategory, level: Double)] = [
        .hover: (.hover, .interface, 1), .press: (.select, .interface, 1), .select: (.select, .interface, 0.7),
        .step: (.nav, .interface, 1), .tab: (.tab, .interface, 1), .toggleOn: (.toggleOn, .interface, 1),
        .toggleOff: (.toggleOff, .interface, 1), .focus: (.focus, .interface, 1), .expand: (.expand, .interface, 1),
        .collapse: (.collapse, .interface, 1), .popupOpen: (.popupOpen, .interface, 1),
        .popupClose: (.popupClose, .interface, 1), .link: (.enter, .interface, 1), .brand: (.discovery, .interface, 1),
        .spaceEntered: (.shift, .interface, 1), .worldEntered: (.portal, .interface, 1),
        .windowOpen: (.open, .interface, 1),
        .windowZoom: (.expand, .interface, 1), .windowRestore: (.collapse, .interface, 1),
        .windowMinimize: (.collapse, .interface, 1), .windowClose: (.close, .interface, 1),
        .fullScreenEnter: (.enter, .interface, 1), .fullScreenExit: (.back, .interface, 1),
        .formSend: (.send, .interface, 1), .formSignedIn: (.discovery, .interface, 1),
        .formFailed: (.error, .interface, 1), .formBlocked: (.warning, .interface, 1),
        .undo: (.undo, .interface, 1), .drop: (.drop, .interface, 1),
        .jobSucceeded: (.success, .alerts, 1), .jobFailed: (.error, .alerts, 1), .attention: (.warning, .alerts, 1),
        .arrived: (.discovery, .alerts, 1), .milestone: (.achievement, .alerts, 1), .startup: (.startup, .alerts, 1),
    ]
}

extension SoundCue {
    /// A move between two pages or destinations in order: `tab`, towards where it goes (§2). nil when it stays where
    /// it was, which is silent; without a direction when either place is unknown.
    public static func tab(from old: Int?, to new: Int?) -> SoundCue? {
        guard let old, let new else { return SoundCue(.tab) }
        return old == new ? nil : SoundCue(.tab, direction: new > old ? 1 : -1)
    }
}

extension SoundTheme {
    /// §3: the theme a skin of the catalog sounds in (its id, as `ThemeSkin.rawValue`), in light or dark. nil: the
    /// skin has no voice yet, and the app stays quiet with it.
    public static func forSkin(_ skin: String, dark: Bool) -> SoundTheme? {
        switch skin {
        case "glass": dark ? .dark : .light
        case "classicMac", "pixel": .pixel
        case "win9x": .win99
        case "terminal": .matrix
        case "gothic": .sangre
        case "y2k", "chrome": .y2k
        default: nil
        }
    }
}

/// What the app does with its sounds while this machine records (nu9ve-recording-v1 `quiet`).
public enum SoundRecordingPolicy: String, CaseIterable, Sendable {
    /// Everything keeps sounding. The default: quieting is the person's choice.
    case keepPlaying = "keep_playing"
    /// The interface is quiet; results of the app's work and notices still sound.
    case quietInterface = "quiet_interface"
    /// Nothing sounds, notices included.
    case quietAll = "quiet_all"
}

/// The `sound` object of the Appearance record (§7), read field by field: what is missing or wrong takes its
/// default, volumes are clamped to 0…1, and a mix key that is not a category name is left out.
public struct SoundSettings: Equatable, Sendable {
    public var enabled: Bool
    /// The master volume.
    public var volume: Double
    public var haptics: Bool
    /// Each channel's volume under the master; a channel not listed plays at 1.
    public var mix: [SoundCategory: Double]
    public var whileRecording: SoundRecordingPolicy
    /// The interface and results are quiet while the app plays or records audio of its own (`SoundContext.playback`).
    /// Off by default: they sound over it unless the person turns this on.
    public var quietWhilePlaying: Bool

    public static let `default` = SoundSettings(
        enabled: true, volume: 0.6, haptics: true,
        mix: [.interface: 1, .alerts: 1, .notifications: 1], whileRecording: .keepPlaying, quietWhilePlaying: false)

    public init(enabled: Bool, volume: Double, haptics: Bool, mix: [SoundCategory: Double],
                whileRecording: SoundRecordingPolicy, quietWhilePlaying: Bool = false) {
        self.enabled = enabled
        self.volume = volume
        self.haptics = haptics
        self.mix = mix
        self.whileRecording = whileRecording
        self.quietWhilePlaying = quietWhilePlaying
    }

    /// From the bytes of the `sound` object; anything unreadable gives the defaults.
    public init(data: Data) {
        self = .default
        guard let doc = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return }
        if let on = Self.bool(doc["enabled"]) { enabled = on }
        volume = Self.unit(doc["volume"]) ?? volume
        if let on = Self.bool(doc["haptics"]) { haptics = on }
        if let channels = doc["mix"] as? [String: Any] {
            for (name, value) in channels {
                guard let category = SoundCategory(rawValue: name), let level = Self.unit(value) else { continue }
                mix[category] = level
            }
        }
        if let policy = (doc["while_recording"] as? String).flatMap(SoundRecordingPolicy.init(rawValue:)) {
            whileRecording = policy
        }
        if let on = Self.bool(doc["quiet_while_playing"]) { quietWhilePlaying = on }
    }

    /// Canonical JSON (sorted keys), as the app stores it in its Appearance record.
    public var data: Data {
        let object: [String: Any] = [
            "enabled": enabled, "volume": volume, "haptics": haptics,
            "mix": Dictionary(uniqueKeysWithValues: mix.map { ($0.key.rawValue, $0.value) }),
            "while_recording": whileRecording.rawValue, "quiet_while_playing": quietWhilePlaying,
        ]
        return (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data("{}".utf8)
    }

    /// A channel's volume, 1 when the settings do not list it.
    public func level(of category: SoundCategory) -> Double { mix[category] ?? 1 }

    private static func bool(_ v: Any?) -> Bool? {
        guard let n = v as? NSNumber, CFGetTypeID(n) == CFBooleanGetTypeID() else { return nil }
        return n.boolValue
    }

    private static func unit(_ v: Any?) -> Double? {
        guard let n = v as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(), n.doubleValue.isFinite else { return nil }
        return min(max(n.doubleValue, 0), 1)
    }
}

/// What the app knows of its moment (§6). The app keeps it current.
public struct SoundContext: Equatable, Sendable {
    /// The app is frontmost.
    public var active: Bool
    /// macOS «Play user interface sound effects» (Windows: the sound scheme). Off, the interface is quiet.
    public var systemEffects: Bool
    /// nu9ve-recording-v1 `quiet`: someone on this machine records or counts down to it.
    public var recording: Bool
    /// The app plays or records audio of its own, or shows video full screen (`PlaybackRegistry.isPlaying` on macOS).
    /// It quiets only with `SoundSettings.quietWhilePlaying`.
    public var playback: Bool
    /// VoiceOver or Narrator is on: they have their own sounds, so no hover.
    public var screenReader: Bool

    public static let calm = SoundContext(active: true, systemEffects: true, recording: false, playback: false,
                                          screenReader: false)

    public init(active: Bool, systemEffects: Bool, recording: Bool, playback: Bool, screenReader: Bool) {
        self.active = active
        self.systemEffects = systemEffects
        self.recording = recording
        self.playback = playback
        self.screenReader = screenReader
    }
}

/// The gain a sound plays at (volume × channel × level), or why it is quiet.
public enum SoundDecision: Equatable, Sendable {
    case plays(gain: Double)
    case quiet(Reason)

    public enum Reason: String, Sendable {
        case off, recording, system, playback, background, muted
        case screenReader = "screen_reader"
        case noVoice = "no_voice"
    }

    public var gain: Double? { if case .plays(let gain) = self { gain } else { nil } }

    /// §6 and §7 for a component signal.
    public static func of(_ signal: SoundCue, settings: SoundSettings, context: SoundContext) -> SoundDecision {
        decide(signal: signal, settings: settings, context: context)
    }

    /// §6 and §7 for the theme sound of a system notice: it asks only the settings and the recording.
    public static func ofNotification(settings: SoundSettings, context: SoundContext) -> SoundDecision {
        decide(signal: nil, settings: settings, context: context)
    }

    private static func decide(signal: SoundCue?, settings: SoundSettings, context: SoundContext) -> SoundDecision {
        guard settings.enabled else { return .quiet(.off) }
        let category = signal?.category ?? .notifications
        let policy = settings.whileRecording
        if context.recording, policy == .quietAll || (policy == .quietInterface && category == .interface) {
            return .quiet(.recording)
        }
        if let signal {
            guard context.systemEffects else { return .quiet(.system) }
            guard !(context.playback && settings.quietWhilePlaying) else { return .quiet(.playback) }
            guard context.active || signal.soundsInBackground else { return .quiet(.background) }
            if context.screenReader, signal.gesture == .hover { return .quiet(.screenReader) }
        }
        let gain = settings.volume * settings.level(of: category) * (signal?.level ?? 1)
        return gain > 0 ? .plays(gain: gain) : .quiet(.muted)
    }
}
