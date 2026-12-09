import Foundation

/// Where a decided sound goes: the real `SoundPlayer`, or a stand-in in tests that plays nothing.
@MainActor
public protocol SoundSink: AnyObject {
    func prepare(theme: SoundTheme, actions: [SoundGesture])
    func play(_ action: SoundGesture, theme: SoundTheme, expression: SoundPlayer.Expression, now: Date)
}

extension SoundPlayer: SoundSink {}

/// An app's interface sounds (nu9ve-sound-v1): signals in, the settings and the moment decide, the player plays.
///
/// The app owns the settings (it stores `settings.data` in its Appearance record), keeps `context` current (frontmost,
/// the system's interface effects, `quiet` of nu9ve-recording-v1, its own playback, VoiceOver) and sets `theme` from
/// its skin with `SoundTheme.forSkin`. The components only report signals (§0).
@MainActor
public final class InterfaceSounds {
    /// What a click plays first: rendered ahead when the theme changes (§5).
    public static let ready: [SoundGesture] = [.hover, .select, .tab, .nav, .toggleOn, .toggleOff, .popupOpen, .popupClose]

    public var settings: SoundSettings
    public var context: SoundContext
    /// nil: the skin has no voice, and nothing sounds.
    public var theme: SoundTheme? {
        didSet { if let theme, theme != oldValue { output.prepare(theme: theme, actions: Self.ready) } }
    }
    /// Whether the person has seen the first-sound line (§7); the app stores it.
    public var noticeShown: Bool
    /// Called once, at the first sound, while `noticeShown` is false: the app shows «Los sonidos de la interfaz están
    /// encendidos · Silenciar · Ajustes» and stores that it did.
    public var onFirstSound: (() -> Void)?

    private let output: any SoundSink
    private let clock: () -> Date

    public init(settings: SoundSettings = .default, context: SoundContext = .calm, theme: SoundTheme?,
                noticeShown: Bool = false, output: (any SoundSink)? = nil, clock: @escaping () -> Date = Date.init) {
        self.settings = settings
        self.context = context
        self.theme = theme
        self.noticeShown = noticeShown
        self.output = output ?? SoundPlayer()
        self.clock = clock
        if let theme { self.output.prepare(theme: theme, actions: Self.ready) }
    }

    /// Plays what `signal` sounds like, if the settings and the moment allow it. `placement`: where it happened, −1 the
    /// far left of the window and 1 the far right; `intensity`: 0…1 for a gesture with a real force.
    @discardableResult
    public func play(_ signal: SoundCue, placement: Double = 0, intensity: Double? = nil) -> SoundDecision {
        guard let theme else { return .quiet(.noVoice) }
        let decision = SoundDecision.of(signal, settings: settings, context: context)
        guard let gain = decision.gain else { return decision }
        if !noticeShown {
            noticeShown = true
            onFirstSound?()
        }
        let hint = SoundHint(direction: signal.direction, durationMs: signal.durationMs)
        output.play(signal.gesture, theme: theme,
                    expression: .init(hint: hint, placement: placement, intensity: intensity, level: Float(gain)),
                    now: clock())
        return decision
    }

    /// Whether a system notice may carry its theme sound now, and at what gain.
    public func notificationSound() -> SoundDecision {
        SoundDecision.ofNotification(settings: settings, context: context)
    }
}
