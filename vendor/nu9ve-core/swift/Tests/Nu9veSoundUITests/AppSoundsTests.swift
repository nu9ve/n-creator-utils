import AppKit
import Foundation
import Nu9veJSON
import Nu9vePeriod
import Nu9veRecording
import Nu9veSound
@testable import Nu9veSoundUI
import Nu9veTheme
import NuMacShell
import SwiftUI
import Testing

// nu9ve-sound-v1 attached to an app, without opening audio: a sink writes down what the player would get.

@MainActor
private final class Sink: SoundSink {
    var played: [(gesture: SoundGesture, theme: SoundTheme, expression: SoundPlayer.Expression)] = []
    func prepare(theme: SoundTheme, actions: [SoundGesture]) {}
    func play(_ action: SoundGesture, theme: SoundTheme, expression: SoundPlayer.Expression, now: Date) {
        played.append((action, theme, expression))
    }
}

/// Defaults in memory, so a test leaves no preferences behind. They post the change as the real ones do.
private final class MemoryDefaults: UserDefaults {
    private var values: [String: Any] = [:]
    override func object(forKey key: String) -> Any? { values[key] }
    override func data(forKey key: String) -> Data? { values[key] as? Data }
    override func bool(forKey key: String) -> Bool { values[key] as? Bool ?? false }
    override func set(_ value: Any?, forKey key: String) { store(value, key) }
    override func set(_ value: Bool, forKey key: String) { store(value, key) }

    private func store(_ value: Any?, _ key: String) {
        values[key] = value
        NotificationCenter.default.post(name: UserDefaults.didChangeNotification, object: self)
    }
}

/// An app with its Appearance record in its defaults.
@MainActor
private final class App {
    static let key = "appearance.v1"
    static let reading = AppearanceRecord.Reading(
        defaults: AppearanceRecord(skin: "glass", base: ThemeColor(0.2, 0.4, 0.9), mode: .light), skins: ThemeSkin.allCases)
    let defaults: UserDefaults = MemoryDefaults()
    let playback = PlaybackRegistry()
    let sink = Sink()
    lazy var sounds = make()

    var record: AppearanceRecord {
        get { AppearanceRecord(data: defaults.data(forKey: Self.key), reading: Self.reading) }
        set { defaults.set(newValue.data, forKey: Self.key) }
    }

    func make() -> AppSounds {
        AppSounds(source: .appearance(load: { self.record }, save: { self.record = $0 }), defaults: defaults, playback: playback)
    }

    func end() { sounds.detach() }
}

@MainActor
@Suite("App sounds")
struct AppSoundsTests {
    @Test func nothingSoundsUntilAttachedButTheSettingsWork() {
        let app = App()
        defer { app.end() }
        #expect(app.sounds.play(SoundCue(.press)) == nil)
        #expect(!app.sounds.isAttached && !app.sounds.notificationSoundAllowed)
        #expect(app.sounds.settings == .default)
        app.sounds.toggleMuted()
        #expect(app.sounds.muted && !app.record.sound.enabled)
        app.sounds.attach(output: app.sink)
        #expect(app.sounds.play(SoundCue(.press)) == .quiet(.off))
        #expect(app.sounds.play(nil) == nil)
    }

    @Test func muteIsDurableAndTheMixScalesTheGain() {
        let app = App()
        defer { app.end() }
        app.sounds.attach(output: app.sink)
        app.sounds.change { $0.volume = 0.5; $0.mix[.alerts] = 0.5 }
        #expect(app.sounds.play(SoundCue(.jobSucceeded)) == .plays(gain: 0.25))
        app.sounds.mute()
        app.sounds.mute()
        #expect(app.sounds.muted, "the line's button never unmutes")
        #expect(app.make().muted, "another launch reads it back")
        #expect(app.record.skin == "glass")
    }

    @Test func aChangeStartsFromWhatIsSavedNow() {
        let app = App()
        defer { app.end() }
        _ = app.sounds
        var record = app.record
        record.sound.volume = 0.1
        app.record = record
        app.sounds.change { $0.haptics = false }
        #expect(app.sounds.settings.volume == 0.1 && !app.record.sound.haptics)
    }

    @Test func aNewSkinShiftsInItsOwnVoiceOnce() {
        let app = App()
        defer { app.end() }
        app.sounds.attach(output: app.sink)
        app.record.skin = "terminal"
        app.sounds.changed()
        app.sounds.changed()
        #expect(app.sink.played.map(\.gesture) == [.shift])
        #expect(app.sink.played.map(\.theme) == [.matrix])
    }

    @Test func changesInTheDefaultsArriveByThemselves() async throws {
        let app = App()
        defer { app.end() }
        app.sounds.attach(output: app.sink)
        app.record.skin = "win9x"
        for _ in 0..<200 where app.sink.played.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        #expect(app.sink.played.map(\.theme) == [.win99])
        var record = app.record
        record.sound.enabled = false
        app.record = record
        for _ in 0..<200 where !app.sounds.muted { try await Task.sleep(for: .milliseconds(10)) }
        #expect(app.sounds.muted)
    }

    @Test func theVoiceFollowsTheWindowAtEachSound() {
        let app = App()
        defer { app.end() }
        app.sounds.attach(output: app.sink)
        app.sounds.play(SoundCue(.press))
        app.record.mode = .dark
        app.sounds.play(SoundCue(.press))
        #expect(app.sink.played.map(\.theme) == [.light, .dark])
    }

    @Test func aSkinOfTheAppTakesTheVoiceTheAppGives() {
        var look = SoundLook(skin: "paper", voice: .cyber)
        let sounds = AppSounds(source: SoundSource(settings: { .default }, save: { _ in }, look: { look }),
                               defaults: MemoryDefaults(), playback: PlaybackRegistry())
        let sink = Sink()
        sounds.attach(output: sink)
        sounds.play(SoundCue(.press))
        #expect(sink.played.map(\.theme) == [.cyber] && sounds.hasVoice)
        look = SoundLook(skin: "grain", voice: nil)
        sounds.changed()
        #expect(sounds.play(SoundCue(.press)) == .quiet(.noVoice))
        #expect(!sounds.hasVoice && sink.played.count == 1)
    }

    @Test func playbackQuietsByChoiceAndTheTouchFollows() {
        let app = App()
        defer { app.end() }
        app.sounds.attach(output: app.sink)
        let token = app.playback.begin()
        #expect(app.sounds.play(SoundCue(.press))?.gain != nil, "the option is off by default")
        app.sounds.change { $0.quietWhilePlaying = true }
        #expect(app.playback.keepsInterfaceQuiet)
        #expect(app.sounds.play(SoundCue(.press)) == .quiet(.playback))
        #expect(app.sounds.notificationSoundAllowed)
        token.end()
        #expect(app.sounds.play(SoundCue(.press))?.gain != nil)
        // Read at launch, before any sound: the touch needs it without attaching.
        app.playback.quietWhilePlaying = false
        _ = app.make()
        #expect(app.playback.quietWhilePlaying)
    }

    @Test func theAppsOwnRecordingCountsAtOnce() {
        let app = App()
        defer { app.end() }
        app.sounds.attach(output: app.sink)
        app.sounds.recording = true
        #expect(app.sounds.play(SoundCue(.press))?.gain != nil)
        app.sounds.change { $0.whileRecording = .quietAll }
        #expect(app.sounds.play(SoundCue(.jobSucceeded)) == .quiet(.recording))
        #expect(!app.sounds.notificationSoundAllowed)
        // The end of the recording sounds after its capture closed.
        #expect(app.sounds.play(SoundCue(.jobSucceeded), adjusting: { $0.recording = false })?.gain != nil)
        app.sounds.change { $0.whileRecording = .quietInterface }
        #expect(app.sounds.play(SoundCue(.jobFailed))?.gain != nil)
        #expect(app.sounds.play(SoundCue(.press)) == .quiet(.recording))
    }

    @Test func adjustingTheMomentLastsOneSound() {
        let app = App()
        defer { app.end() }
        var away = SoundContext.calm
        away.active = false
        app.sounds.attach(output: app.sink, context: away)
        #expect(app.sounds.play(SoundCue(.popupOpen, durationMs: 300), adjusting: { $0.active = true })?.gain != nil)
        #expect(app.sounds.play(SoundCue(.popupOpen)) == .quiet(.background))
        app.sounds.jobsEnded(failed: true)
        #expect(app.sink.played.map(\.gesture) == [.popupOpen, .error])
        #expect(app.sink.played.first?.expression.hint.durationMs == 300)
    }

    @Test func theFirstSoundShowsTheNoticeOncePerInstallation() {
        let app = App()
        defer { app.end() }
        var told = 0
        app.sounds.onFirstSound = { told += 1 }
        app.sounds.change { $0.enabled = false }
        app.sounds.attach(output: app.sink)
        app.sounds.play(SoundCue(.press))
        #expect(!app.sounds.showNotice, "a quiet decision is not the first sound")
        app.sounds.toggleMuted()
        app.sounds.play(SoundCue(.press))
        app.sounds.play(SoundCue(.press))
        #expect(app.sounds.showNotice && told == 1)
        let again = app.make()
        again.attach(output: app.sink)
        defer { again.detach() }
        again.play(SoundCue(.press))
        #expect(!again.showNotice)
    }

    @Test func decisionsAreReported() {
        let app = App()
        defer { app.end() }
        var seen: [SoundDecision] = []
        app.sounds.onDecision = { seen.append($1) }
        app.sounds.attach(output: app.sink)
        app.sounds.play(SoundCue(.jobSucceeded))
        app.sounds.mute()
        app.sounds.play(SoundCue(.jobSucceeded))
        #expect(seen == [.plays(gain: 0.6), .quiet(.off)])
    }

    @Test func detachedItIsSilentAgain() {
        let app = App()
        defer { app.end() }
        app.sounds.attach(output: app.sink)
        app.sounds.detach()
        #expect(!app.sounds.isAttached && app.sounds.play(SoundCue(.press)) == nil)
    }

    @Test func settingsAloneUnderAKey() {
        let app = App()
        defer { app.end() }
        let source = SoundSource.stored(key: "sound.v1", in: app.defaults) { SoundLook(skin: "terminal", voice: .matrix) }
        let sounds = AppSounds(source: source, defaults: app.defaults, playback: app.playback)
        #expect(sounds.settings == .default)
        sounds.change { $0.volume = 0.25 }
        #expect(app.defaults.data(forKey: "sound.v1").map(SoundSettings.init(data:))?.volume == 0.25)
    }

    @Test func movesBetweenPagesSoundTowardsWhereTheyGo() {
        #expect(SoundCue.tab(from: 0, to: 2) == SoundCue(.tab, direction: 1))
        #expect(SoundCue.tab(from: 2, to: 1) == SoundCue(.tab, direction: -1))
        #expect(SoundCue.tab(from: 1, to: 1) == nil)
        #expect(SoundCue.tab(from: nil, to: 1) == SoundCue(.tab))
    }
}

@Suite("Sound in the Appearance record")
struct AppearanceSoundTests {
    private let reading = AppearanceRecord.Reading(
        defaults: AppearanceRecord(skin: "glass", base: ThemeColor(0.2, 0.4, 0.9)), skins: ThemeSkin.allCases)

    @Test func aRecordWithoutSoundGivesTheDefaults() {
        #expect(reading.defaults.sound == .default)
    }

    @Test func settingsRoundTripThroughTheSavedBytes() throws {
        var record = reading.defaults
        record.sound.enabled = false
        record.sound.volume = 0.25
        record.sound.mix[.alerts] = 0.5
        record.sound.whileRecording = .quietInterface
        let again = AppearanceRecord(data: record.data, reading: reading)
        #expect(again.sound == record.sound && again.skin == "glass")
        let saved = try #require(try JSONSerialization.jsonObject(with: record.data) as? [String: Any])
        let sound = try #require(saved["sound"] as? [String: Any])
        #expect(sound["enabled"] as? Bool == false && sound["while_recording"] as? String == "quiet_interface")
    }

    @Test func aWrongObjectReadsFieldByFieldAndWhatIsUnknownSurvives() throws {
        let raw = Data(#"""
        {"version": 1, "skin": "terminal", "base": "#FFBB5C", "future": {"x": 1},
         "sound": {"enabled": "yes", "volume": 7, "mix": {"interface": 0.3, "Bad Name": 1}, "while_recording": "loud",
                   "later": 4}}
        """#.utf8)
        var record = AppearanceRecord(data: raw, reading: reading)
        #expect(record.sound.enabled && record.sound.volume == 1 && record.sound.whileRecording == .keepPlaying)
        #expect(record.sound.level(of: .interface) == 0.3 && record.sound.mix.count == 3)
        record.sound.haptics = false
        let saved = try #require(try JSONSerialization.jsonObject(with: record.data) as? [String: Any])
        #expect((saved["future"] as? [String: Any])?["x"] as? Int == 1 && saved["skin"] as? String == "terminal")
        #expect((saved["sound"] as? [String: Any])?["later"] as? Int == 4)
        #expect((saved["sound"] as? [String: Any])?["haptics"] as? Bool == false)
    }

    @Test func resettingTheLookKeepsTheSounds() {
        var record = reading.defaults
        record.sound.enabled = false
        #expect(!record.reset(to: reading.defaults).sound.enabled)
    }

    @Test func theVoiceIsTheSkinsInItsMode() {
        var record = reading.defaults
        #expect(record.voice(systemDark: true) == .dark && record.voice(systemDark: false) == .light)
        record.skin = "classicMac"
        #expect(record.voice(systemDark: true) == .pixel)
        record.skin = "paper"
        #expect(record.voice(systemDark: false) == nil)
    }
}

@MainActor
@Suite("Sound views")
struct SoundViewsTests {
    @Test func theLineAndTheRowsRenderInEverySkin() throws {
        let app = App()
        defer { app.end() }
        for skin in ThemeSkin.allCases {
            app.record.skin = skin.rawValue
            app.sounds.showNotice = true
            let colors = SkinControlColors(skin: skin, roles: ThemeRoles(skin: skin, dark: false, base: ThemeColor(0.2, 0.4, 0.9)))
            let line = ImageRenderer(content: SoundNoticeLine(sounds: app.sounds) {}.frame(width: 500).environment(\.skinControls, colors))
            #expect(try #require(line.cgImage).height > Int(20 * line.scale))
            let rows = VStack(alignment: .leading, spacing: 10) { SoundSettingsRows(sounds: app.sounds, appName: "Prueba") }
                .frame(width: 500).environment(\.skinControls, colors)
            let image = ImageRenderer(content: rows)
            #expect(try #require(image.cgImage).height > Int(180 * image.scale))
        }
        app.sounds.showNotice = false
        #expect(ImageRenderer(content: SoundNoticeLine(sounds: app.sounds)).cgImage == nil, "nothing to draw")
    }

    /// With `NU9VE_SOUND_SHOTS=<folder>`, writes the rows as PNG in a stack and in both kinds of form, to look at.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["NU9VE_SOUND_SHOTS"] != nil))
    func theRowsToLookAt() throws {
        let folder = URL(fileURLWithPath: ProcessInfo.processInfo.environment["NU9VE_SOUND_SHOTS"] ?? "")
        let app = App()
        defer { app.end() }
        let rows = SoundSettingsRows(sounds: app.sounds, appName: "Prueba", rows: [.whilePlaying, .whileRecording, .haptics])
        let views: [(String, AnyView)] = [
            ("stack", AnyView(VStack(alignment: .leading, spacing: 10) { rows }.padding())),
            ("grouped", AnyView(Form { Section { rows } }.formStyle(.grouped))),
            ("columns", AnyView(Form { rows }.formStyle(.columns).padding()))
        ]
        for (name, view) in views {
            let host = NSHostingView(rootView: view)
            host.frame = NSRect(x: 0, y: 0, width: 560, height: 460)
            let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.appearance = NSAppearance(named: .aqua)
            window.contentView = host
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.05))
            let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: bitmap)
            try bitmap.representation(using: .png, properties: [:])?.write(to: folder.appendingPathComponent("\(name).png"))
        }
    }
}
