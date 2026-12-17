import Foundation
import Nu9veSound
import Nu9veTheme
import Testing

// data/sound-examples-v1.json, written by scripts/sound-examples.py: the same signals, skins, settings and moments
// must give the same answers here. Nothing here opens the audio hardware.

private struct Examples: Decodable {
    struct Signal: Decodable { let signal: String, gesture: String, category: String, level: Double }
    struct Skin: Decodable { let skin: String, dark: Bool, theme: String? }
    struct Settings: Decodable {
        let enabled: Bool, volume: Double, haptics: Bool, mix: [String: Double], while_recording: String,
            quiet_while_playing: Bool
    }
    struct SettingsCase: Decodable { let name: String, text: String, settings: Settings }
    struct Context: Decodable { let active: Bool, system_effects: Bool, recording: Bool, playback: Bool, screen_reader: Bool }
    struct Decision: Decodable { let plays: Bool, gain: Double?, reason: String? }
    struct DecisionCase: Decodable {
        let name: String, signal: String, settings: Settings, context: Context, decision: Decision
    }
    let background: [String]
    let signals: [Signal]
    let skins: [Skin]
    let settings: [SettingsCase]
    let decisions: [DecisionCase]
}

private func examples() throws -> Examples {
    let url = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("data/sound-examples-v1.json")
    return try JSONDecoder().decode(Examples.self, from: Data(contentsOf: url))
}

private func settings(_ s: Examples.Settings) throws -> SoundSettings {
    SoundSettings(enabled: s.enabled, volume: s.volume, haptics: s.haptics,
                  mix: Dictionary(uniqueKeysWithValues: try s.mix.map { (try #require(SoundCategory(rawValue: $0.key)), $0.value) }),
                  whileRecording: try #require(SoundRecordingPolicy(rawValue: s.while_recording)),
                  quietWhilePlaying: s.quiet_while_playing)
}

@Suite("Sound rules")
struct SoundRulesTests {
    @Test func everySignalPlaysTheReferenceGesture() throws {
        let e = try examples()
        #expect(e.signals.map(\.signal) == SoundCue.Kind.allCases.map(\.rawValue))
        for row in e.signals {
            let signal = SoundCue(try #require(SoundCue.Kind(rawValue: row.signal)))
            #expect(signal.gesture.rawValue == row.gesture, "\(row.signal)")
            #expect(signal.category.rawValue == row.category, "\(row.signal)")
            #expect(signal.level == row.level, "\(row.signal)")
            #expect(signal.soundsInBackground == e.background.contains(row.signal), "\(row.signal)")
        }
    }

    @Test func everySkinHasTheReferenceVoice() throws {
        for row in try examples().skins {
            #expect(SoundTheme.forSkin(row.skin, dark: row.dark)?.rawValue == row.theme, "\(row.skin) dark=\(row.dark)")
        }
        // Every skin of the theme catalog has a voice (§3).
        for skin in ThemeSkin.allCases {
            #expect(SoundTheme.forSkin(skin.rawValue, dark: false) != nil, "\(skin)")
        }
    }

    @Test func settingsAreReadLikeTheReference() throws {
        for row in try examples().settings {
            #expect(SoundSettings(data: Data(row.text.utf8)) == (try settings(row.settings)), "\(row.name)")
        }
        #expect(SoundSettings(data: Data("{}".utf8)) == .default)
    }

    @Test func settingsSurviveTheirOwnBytes() throws {
        var s = SoundSettings.default
        s.volume = 0.35
        s.mix[try #require(SoundCategory(rawValue: "music"))] = 0.2
        s.whileRecording = .quietInterface
        s.quietWhilePlaying = true
        #expect(SoundSettings(data: s.data) == s)
    }

    @Test func decisionsAreTheReference() throws {
        for row in try examples().decisions {
            let c = row.context
            let context = SoundContext(active: c.active, systemEffects: c.system_effects, recording: c.recording,
                                       playback: c.playback, screenReader: c.screen_reader)
            let s = try settings(row.settings)
            let got = row.signal == "notification"
                ? SoundDecision.ofNotification(settings: s, context: context)
                : SoundDecision.of(SoundCue(try #require(SoundCue.Kind(rawValue: row.signal))), settings: s, context: context)
            let want: SoundDecision
            if row.decision.plays {
                want = .plays(gain: try #require(row.decision.gain))
            } else {
                let reason = try #require(row.decision.reason)
                want = .quiet(try #require(SoundDecision.Reason(rawValue: reason)))
            }
            #expect(got == want, "\(row.name)")
        }
    }

    @Test func aCategoryNameIsChecked() {
        #expect(SoundCategory(rawValue: "music") != nil)
        #expect(SoundCategory(rawValue: "Música") == nil)
        #expect(SoundCategory(rawValue: "") == nil)
        #expect(SoundCategory(rawValue: "1st") == nil)
    }
}

/// Plays nothing: it writes down what it was asked.
@MainActor
private final class Silent: SoundSink {
    var prepared: [SoundTheme] = []
    var played: [(SoundGesture, SoundTheme, SoundPlayer.Expression)] = []
    func prepare(theme: SoundTheme, actions: [SoundGesture]) { prepared.append(theme) }
    func play(_ action: SoundGesture, theme: SoundTheme, expression: SoundPlayer.Expression, now: Date) {
        played.append((action, theme, expression))
    }
}

@MainActor
@Suite("Interface sounds")
struct InterfaceSoundsTests {
    @Test func aSignalReachesThePlayerWithItsGainAndMovement() {
        let out = Silent()
        let sounds = InterfaceSounds(theme: .forSkin("terminal", dark: true), output: out)
        #expect(out.prepared == [.matrix])
        sounds.play(SoundCue(.tab, direction: 1), placement: 0.5)
        let (gesture, theme, expression) = out.played[0]
        #expect(gesture == .tab && theme == .matrix)
        #expect(expression.hint.direction == 1 && expression.placement == 0.5 && expression.level == Float(0.6))
        sounds.play(SoundCue(.expand, durationMs: 300))
        #expect(out.played[1].2.hint.durationMs == 300)
    }

    @Test func recordingSoundsByDefaultAndQuietsByChoice() {
        let out = Silent()
        let sounds = InterfaceSounds(theme: .light, output: out)
        sounds.context.recording = true
        #expect(sounds.play(SoundCue(.press)).gain == 0.6)
        #expect(sounds.notificationSound().gain == 0.6)
        sounds.settings.whileRecording = .quietAll
        #expect(sounds.play(SoundCue(.press)) == .quiet(.recording))
        #expect(sounds.notificationSound() == .quiet(.recording))
        #expect(out.played.count == 1)
    }

    @Test func ownPlaybackSoundsByDefaultAndQuietsByChoice() {
        let out = Silent()
        let sounds = InterfaceSounds(theme: .light, output: out)
        sounds.context.playback = true
        #expect(sounds.play(SoundCue(.press)).gain == 0.6, "the option is off by default")
        sounds.settings.quietWhilePlaying = true
        #expect(sounds.play(SoundCue(.press)) == .quiet(.playback))
        #expect(sounds.play(SoundCue(.jobSucceeded)) == .quiet(.playback))
        #expect(sounds.notificationSound().gain == 0.6, "a notice does not ask the playback")
        sounds.context.playback = false
        #expect(sounds.play(SoundCue(.press)).gain == 0.6)
        #expect(out.played.count == 2)
    }

    @Test func theFirstSoundAsksForTheNoticeOnce() {
        let out = Silent()
        var notices = 0
        let sounds = InterfaceSounds(theme: .light, output: out)
        sounds.onFirstSound = { notices += 1 }
        sounds.settings.enabled = false
        sounds.play(SoundCue(.press))
        #expect(notices == 0)
        sounds.settings.enabled = true
        sounds.play(SoundCue(.press))
        sounds.play(SoundCue(.press))
        #expect(notices == 1 && sounds.noticeShown)
    }

    @Test func aSkinWithoutAVoiceIsQuiet() {
        let out = Silent()
        let sounds = InterfaceSounds(theme: .forSkin("dither", dark: false), output: out)
        #expect(sounds.play(SoundCue(.press)) == .quiet(.noVoice))
        #expect(out.played.isEmpty && out.prepared.isEmpty)
        sounds.theme = .win99
        #expect(out.prepared == [.win99])
    }
}
