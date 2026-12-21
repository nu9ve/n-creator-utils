#if os(macOS)
import AppKit
import Nu9veRecording
import Nu9veSound
import NuMacShell
import Observation

/// An app's interface sounds, attached (nu9ve-sound-v1): the views report what happened (`play`), the settings and the
/// moment decide (`InterfaceSounds`), the player plays.
///
/// Nothing sounds until the app calls `attach()`: tests, previews and QA runs never do, so they never open audio. The
/// settings work without attaching, for a capture of the settings page.
///
/// The moment (§6) is read at each sound: the app in front, the system's interface effects, VoiceOver, the app's own
/// playback (`PlaybackRegistry`) and whether this machine records (nu9ve-recording-v1 `quiet`, or `recording`).
@MainActor @Observable
public final class AppSounds {
    public private(set) var settings: SoundSettings
    /// §7: show the line «Los sonidos de la interfaz están encendidos · Silenciar · Ajustes» (`SoundNoticeLine`). It
    /// turns true once per installation, at the first sound; the app or the line turns it off.
    public var showNotice = false

    /// The app itself records: known at once, while the signal's file follows.
    @ObservationIgnored public var recording = false
    /// Called at the first sound, for an app that shows the notice its own way.
    @ObservationIgnored public var onFirstSound: (() -> Void)?
    /// What was asked for and what was decided, for a QA report.
    @ObservationIgnored public var onDecision: ((SoundCue, SoundDecision) -> Void)?

    @ObservationIgnored private let source: SoundSource
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let noticeKey: String
    @ObservationIgnored private let playback: PlaybackRegistry
    @ObservationIgnored private var interface: InterfaceSounds?
    @ObservationIgnored private var skin: String
    @ObservationIgnored private var watcher: RecordingSignalWatcher?
    @ObservationIgnored private var observer: (any NSObjectProtocol)?
    /// A moment given by a test, instead of the system's.
    @ObservationIgnored private var fixed: SoundContext?

    /// `defaults` and `noticeKey`: where the app writes that the first-sound line was shown.
    public init(source: SoundSource, defaults: UserDefaults = .standard, noticeKey: String = "sound.noticeShown",
                playback: PlaybackRegistry = .shared) {
        self.source = source
        self.defaults = defaults
        self.noticeKey = noticeKey
        self.playback = playback
        settings = source.settings()
        skin = source.look().skin
        // The touch follows the same choice (§8), with or without sounds attached.
        playback.quietWhilePlaying = settings.quietWhilePlaying
    }

    // MARK: Attaching

    public var isAttached: Bool { interface != nil }

    /// Starts sounding: the real player, and the recording signal of `recordingFolder`. A second call does nothing.
    public func attach(recordingFolder: URL? = RecordingSignal.directory(
        environment: ProcessInfo.processInfo.environment, home: FileManager.default.homeDirectoryForCurrentUser)) {
        guard interface == nil else { return }
        start(output: nil)
        let watcher = RecordingSignalWatcher(folder: recordingFolder)
        watcher.start()
        self.watcher = watcher
    }

    /// For tests: a sink that plays nothing and a moment that stays as given, except the app's own playback and
    /// `recording`, which add to it. Nothing of the system is read.
    public func attach(output: any SoundSink, context: SoundContext = .calm) {
        guard interface == nil else { return }
        fixed = context
        start(output: output)
    }

    private func start(output: (any SoundSink)?) {
        let look = source.look()
        skin = look.skin
        apply(source.settings())
        let interface = InterfaceSounds(settings: settings, context: moment, theme: look.voice,
                                        noticeShown: defaults.bool(forKey: noticeKey), output: output)
        interface.onFirstSound = { [weak self] in
            guard let self else { return }
            defaults.set(true, forKey: noticeKey)
            showNotice = true
            onFirstSound?()
        }
        self.interface = interface
        if source.followsDefaults {
            // Any object: `@AppStorage` may write through another instance of the same suite. The hop keeps the change
            // out of the view update that wrote it.
            observer = NotificationCenter.default.addObserver(
                forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.changed() }
            }
        }
    }

    /// Stops sounding and listening.
    public func detach() {
        watcher?.stop()
        watcher = nil
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        interface = nil
        fixed = nil
    }

    // MARK: Signals

    /// A component's signal, if the settings and the moment allow it; nil without a signal or while not attached.
    /// `placement`: −1 the window's left edge, 1 its right. `adjusting` changes the moment for this sound only: a
    /// floating panel that is in front although the app is not.
    @discardableResult
    public func play(_ cue: SoundCue?, placement: Double = 0, intensity: Double? = nil,
                     adjusting: ((inout SoundContext) -> Void)? = nil) -> SoundDecision? {
        guard let cue, let interface else { return nil }
        var context = moment
        adjusting?(&context)
        interface.context = context
        interface.theme = source.look().voice
        let decision = interface.play(cue, placement: placement, intensity: intensity)
        onDecision?(cue, decision)
        return decision
    }

    /// The end of one or more long actions: a failure wins over a success (§2). It also sounds with the app in the
    /// background (§6).
    public func jobsEnded(failed: Bool) {
        play(SoundCue(failed ? .jobFailed : .jobSucceeded))
    }

    /// Whether a system notice may carry its theme sound now (§6, nu9ve-notifications-v1 §7). False while not attached.
    public var notificationSoundAllowed: Bool {
        guard let interface else { return false }
        interface.context = moment
        return interface.notificationSound().gain != nil
    }

    // MARK: Settings

    /// For the menu's title: «Silenciar sonidos» or «Sonidos: silenciados» (§7).
    public var muted: Bool { !settings.enabled }

    /// Changes the settings and saves them at once, over what is saved now.
    public func change(_ edit: (inout SoundSettings) -> Void) {
        var next = source.settings()
        edit(&next)
        source.save(next)
        apply(next)
    }

    /// The menu's «Silenciar»: durable.
    public func toggleMuted() { change { $0.enabled.toggle() } }

    /// The first-sound line's «Silenciar»: it never turns the sounds back on.
    public func mute() { change { $0.enabled = false } }

    /// The settings or the look changed outside (the Appearance page, another window): reads both again. A new skin
    /// sounds `shift` in its own voice (§3). A store that publishes its changes calls this after the value is set.
    public func changed() {
        apply(source.settings())
        let now = source.look().skin
        guard now != skin else { return }
        skin = now
        play(SoundCue(.spaceEntered))
    }

    private func apply(_ next: SoundSettings) {
        if settings != next { settings = next }
        interface?.settings = next
        playback.quietWhilePlaying = next.quietWhilePlaying
    }

    // MARK: The moment (§6)

    /// The skin the window shows now has a voice.
    public var hasVoice: Bool { source.look().voice != nil }

    private var moment: SoundContext {
        var now = fixed ?? SoundContext(
            active: NSApplication.shared.isActive, systemEffects: Self.systemEffectsOn, recording: false, playback: false,
            screenReader: NSWorkspace.shared.isVoiceOverEnabled)
        now.recording = now.recording || recording || (watcher?.derived.quiet ?? false)
        now.playback = now.playback || playback.isPlaying
        return now
    }

    /// «Reproducir efectos de sonido de la interfaz» (Ajustes del Sistema › Sonido); missing, on.
    public static var systemEffectsOn: Bool {
        UserDefaults.standard.object(forKey: "com.apple.sound.uiaudio.enabled") as? Bool ?? true
    }
}
#endif
