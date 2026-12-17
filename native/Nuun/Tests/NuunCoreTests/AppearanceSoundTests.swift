import Foundation
import Nu9veSound
import Nu9veTheme
import NuunCore
import Testing

/// nu9ve-sound-v1 §7: the sound settings as the `sound` object of the Appearance record.
@Suite struct AppearanceSoundTests {
    private let reading = NuunAppearance.reading

    @Test func aRecordWithoutSoundGivesTheDefaults() {
        let settings = NuunAppearance.sound(NuunAppearance.defaults)
        #expect(settings == .default)
        #expect(settings.enabled && settings.volume == 0.6 && settings.whileRecording == .keepPlaying
                && !settings.quietWhilePlaying)
    }

    @Test func settingsRoundTripThroughTheSavedBytes() {
        var settings = SoundSettings.default
        settings.enabled = false
        settings.volume = 0.25
        settings.mix[.alerts] = 0.5
        settings.whileRecording = .quietInterface
        let record = NuunAppearance.setting(settings, in: NuunAppearance.defaults)
        let again = AppearanceRecord(data: record.data, reading: reading)
        #expect(NuunAppearance.sound(again) == settings)
        // The look is untouched and `sound` is one object of the record (theme §4), with the contract's field names.
        #expect(again.skin == NuunAppearance.defaults.skin && again.base == NuunAppearance.defaults.base)
        let saved = try? JSONSerialization.jsonObject(with: record.data) as? [String: Any]
        let sound = saved?["sound"] as? [String: Any]
        #expect(sound?["enabled"] as? Bool == false && sound?["while_recording"] as? String == "quiet_interface")
    }

    @Test func aWrongSoundObjectReadsFieldByFieldAndOtherKeysSurvive() throws {
        let raw = Data(#"""
        {"version": 1, "skin": "terminal", "base": "#FFBB5C", "future": {"x": 1},
         "sound": {"enabled": "yes", "volume": 7, "mix": {"interface": 0.3, "Bad Name": 1}, "while_recording": "loud"}}
        """#.utf8)
        let record = AppearanceRecord(data: raw, reading: reading)
        let settings = NuunAppearance.sound(record)
        #expect(settings.enabled && settings.volume == 1 && settings.whileRecording == .keepPlaying)
        #expect(settings.level(of: .interface) == 0.3 && settings.mix.count == 3)
        // Writing the sound back keeps the keys the record does not read.
        let written = NuunAppearance.setting(settings, in: record)
        let saved = try #require(try JSONSerialization.jsonObject(with: written.data) as? [String: Any])
        #expect((saved["future"] as? [String: Any])?["x"] as? Int == 1 && saved["skin"] as? String == "terminal")
    }
}
