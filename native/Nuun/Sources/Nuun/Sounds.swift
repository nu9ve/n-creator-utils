import AppKit
import NuMacShell
import Nu9veRecording
import Nu9veSound
import Nu9veTheme
import NuunCore
import SwiftUI

/// nu9ve-sound-v1 in nüün: the views report what happened (`play`), the settings of the Appearance record and the
/// moment decide (`InterfaceSounds`), the core's player plays.
///
/// Nothing sounds until the app attaches (`attach`, after QA): tests, QA captures and previews never open audio. The
/// settings live in the Appearance record (`sound`, §7), so they survive reinstalling; whether the first-sound line
/// was shown is per installation (`UserDefaults`). The same glue as nove's `NoveSounds`; a candidate for the core
/// once a third app needs it.
@MainActor @Observable final class NuunSounds {
    static let shared = NuunSounds()

    /// §7: the line «Los sonidos de la interfaz están encendidos · Silenciar · Ajustes», once.
    var showNotice = false
    /// Mirrors the record, for the menu titles and the settings view.
    private(set) var muted = !SoundSettings.default.enabled

    static let noticeKey = "sound.noticeShown"

    @ObservationIgnored private var sounds: InterfaceSounds?
    @ObservationIgnored private var watcher: RecordingSignalWatcher?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private var skin = ""

    func attach() {
        guard sounds == nil else { return }
        let record = NuunAppearance.load()
        let settings = NuunAppearance.sound(record)
        muted = !settings.enabled
        PlaybackRegistry.shared.quietWhilePlaying = settings.quietWhilePlaying
        skin = record.skin
        let interface = InterfaceSounds(settings: settings, context: Self.moment(active: NSApp.isActive),
                                        theme: Self.voice(record), noticeShown: UserDefaults.standard.bool(forKey: Self.noticeKey))
        interface.onFirstSound = { [weak self] in
            UserDefaults.standard.set(true, forKey: Self.noticeKey)
            self?.showNotice = true
        }
        sounds = interface
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { _ in
            Task { @MainActor in NuunSounds.shared.recordChanged() }
        })
        for name in [NSApplication.didBecomeActiveNotification, NSApplication.didResignActiveNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { _ in
                Task { @MainActor in NuunSounds.shared.refreshMoment() }
            })
        }
        // §6: the recording signal's `quiet` (it starts with the countdown), as Stalker or any suite app writes it.
        let watcher = RecordingSignalWatcher(folder: RecordingSignal.directory(
            environment: ProcessInfo.processInfo.environment, home: FileManager.default.homeDirectoryForCurrentUser))
        watcher.onChange = { derived in Task { @MainActor in NuunSounds.shared.sounds?.context.recording = derived.quiet } }
        watcher.start()
        self.watcher = watcher
    }

    /// A view's signal. `placement`: −1 the window's left edge, 1 its right.
    @discardableResult
    func play(_ cue: SoundCue, placement: Double = 0) -> SoundDecision? {
        // §6 (sound 1.1): a voice note playing in the Bandeja is nüün's own playback; it quiets only with the option.
        sounds?.context.playback = PlaybackRegistry.shared.isPlaying
        return sounds?.play(cue, placement: placement)
    }

    /// A move between the destinations of the bar: `tab`, towards where it goes (§2).
    func moved(from old: Int, to new: Int) {
        guard old != new else { return }
        play(SoundCue(.tab, direction: new > old ? 1 : -1))
    }

    /// One of nüün's own windows (Ajustes, Acerca de) opens at the person's gesture: `windowOpen` (§2, core 6401bbb).
    func windowOpened() {
        play(SoundCue(.windowOpen))
    }

    /// The end of one or more long actions: a failure wins over a success (§2, `jobFailed`/`jobSucceeded`). It also
    /// sounds with nüün in the background (§6).
    func actionsEnded(failed: Bool) {
        play(SoundCue(failed ? .jobFailed : .jobSucceeded))
    }

    /// The «Silenciar» of the menus and of the first-sound line: durable, in the Appearance record.
    func toggleMuted() {
        var record = NuunAppearance.load()
        var settings = NuunAppearance.sound(record)
        settings.enabled.toggle()
        record = NuunAppearance.setting(settings, in: record)
        NuunAppearance.save(record)
        recordChanged()
    }

    /// The record changed (Ajustes, the menu, another window): new settings and voice; a new skin sounds `shift` in
    /// its own voice (§3).
    private func recordChanged() {
        let record = NuunAppearance.load()
        let settings = NuunAppearance.sound(record)
        muted = !settings.enabled
        PlaybackRegistry.shared.quietWhilePlaying = settings.quietWhilePlaying
        guard let sounds else { return }
        sounds.settings = settings
        sounds.theme = Self.voice(record)
        if record.skin != skin {
            skin = record.skin
            sounds.play(SoundCue(.spaceEntered))
        }
    }

    private func refreshMoment() {
        guard let sounds else { return }
        sounds.context = Self.moment(active: NSApp.isActive, recording: sounds.context.recording)
    }

    /// §3: the voice of the skin, light or dark as the window shows it.
    static func voice(_ record: AppearanceRecord) -> SoundTheme? {
        let systemDark = NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        return SoundTheme.forSkin(record.skin, dark: record.isDark(systemDark: systemDark))
    }

    /// §6: in front or not, the system's interface effects, VoiceOver. Recording comes from the watcher; playback, from
    /// `PlaybackRegistry` when a cue plays (a voice note in the Bandeja).
    static func moment(active: Bool, recording: Bool = false) -> SoundContext {
        SoundContext(active: active, systemEffects: systemEffectsOn, recording: recording, playback: false,
                     screenReader: NSWorkspace.shared.isVoiceOverEnabled)
    }

    /// «Reproducir efectos de sonido de la interfaz» (Ajustes del Sistema › Sonido); missing, on.
    static var systemEffectsOn: Bool {
        UserDefaults.standard.object(forKey: "com.apple.sound.uiaudio.enabled") as? Bool ?? true
    }
}

/// §7: the first-sound line, discreet and dismissable, above the page.
struct SoundNoticeLine: View {
    @Environment(\.creatorPalette) private var palette
    var sounds = NuunSounds.shared
    let openSettings: () -> Void

    var body: some View {
        if sounds.showNotice {
            HStack(spacing: 10) {
                Image(systemName: "speaker.wave.2").foregroundStyle(palette.muted).accessibilityHidden(true)
                Text("Los sonidos de la interfaz están encendidos").font(.callout)
                Button("Silenciar") { sounds.toggleMuted(); sounds.showNotice = false }
                Button("Ajustes") { sounds.showNotice = false; openSettings() }
                Spacer(minLength: 0)
                Button { sounds.showNotice = false } label: { Image(systemName: "xmark") }
                    .accessibilityLabel("Cerrar")
            }
            .buttonStyle(.borderless)
            .padding(.horizontal, 14).padding(.vertical, 6)
            .background(palette.surface)
        }
    }
}

/// Ajustes › Apariencia, after the skin (§7): on or muted, the master volume, the mix per channel and what happens
/// while this machine records. Haptics: nüün has no haptic responses yet, so the switch is kept in the record and
/// not offered.
struct SoundSettingsSection: View {
    @Environment(\.creatorPalette) private var palette
    @AppStorage(NuunAppearance.key) private var saved = Data()
    private var record: AppearanceRecord { NuunAppearance.record(saved) }
    private var settings: SoundSettings { NuunAppearance.sound(record) }
    private func change(_ edit: (inout SoundSettings) -> Void) {
        var next = settings
        edit(&next)
        saved = NuunAppearance.setting(next, in: record).data
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Sonidos").font(palette.heading(.headline))
            Toggle("Sonidos de interfaz", isOn: Binding(get: { settings.enabled }, set: { on in change { $0.enabled = on } }))
            if !NuunSounds.systemEffectsOn {
                Text("macOS tiene apagados los efectos de sonido de la interfaz (Ajustes del Sistema › Sonido), así que nüün calla aunque estén encendidos aquí.")
                    .font(.caption).foregroundStyle(palette.muted).fixedSize(horizontal: false, vertical: true)
            }
            Group {
                volume("Volumen general", Binding(get: { settings.volume }, set: { value in change { $0.volume = value } }))
                volume("Interfaz", channel(.interface))
                volume("Resultados", channel(.alerts))
                volume("Avisos", channel(.notifications))
                Picker("Mientras se graba", selection: Binding(get: { settings.whileRecording },
                                                                set: { policy in change { $0.whileRecording = policy } })) {
                    Text("Callar todo").tag(SoundRecordingPolicy.quietAll)
                    Text("Callar la interfaz").tag(SoundRecordingPolicy.quietInterface)
                    Text("Seguir sonando").tag(SoundRecordingPolicy.keepPlaying)
                }
                .frame(maxWidth: 360)
                Text("Cuando Stalker u otra app de la suite graba. Callar la interfaz deja sonar el fin de un trabajo largo y los avisos.")
                    .font(.caption).foregroundStyle(palette.muted).fixedSize(horizontal: false, vertical: true)
                Toggle("Callar al reproducir", isOn: Binding(get: { settings.quietWhilePlaying },
                                                             set: { on in change { $0.quietWhilePlaying = on } }))
                Text("Mientras suena una nota de voz en la Bandeja, la interfaz y los resultados callan.")
                    .font(.caption).foregroundStyle(palette.muted).fixedSize(horizontal: false, vertical: true)
            }
            .disabled(!settings.enabled)
        }
    }

    private func channel(_ category: SoundCategory) -> Binding<Double> {
        Binding(get: { settings.level(of: category) }, set: { value in change { $0.mix[category] = value } })
    }

    private func volume(_ title: LocalizedStringKey, _ value: Binding<Double>) -> some View {
        LabeledContent(title) {
            HStack {
                Slider(value: value, in: 0...1).frame(maxWidth: 220)
                Text(verbatim: "\(Int((value.wrappedValue * 100).rounded())) %").monospacedDigit()
                    .frame(width: 44, alignment: .trailing).foregroundStyle(palette.muted)
            }
        }
    }
}
