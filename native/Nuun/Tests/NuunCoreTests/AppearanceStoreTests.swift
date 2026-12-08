import Foundation
import Nu9veTheme
import NuunCore
import Testing

/// nu9ve-theme-v1 §4: the six old keys become one record without losing the person's choice.
@Suite struct AppearanceStoreTests {
    private func store() -> UserDefaults {
        let name = "nuun-appearance-tests-" + UUID().uuidString
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    @Test func nothingSavedIsNuunsIdentity() {
        let defaults = store()
        let record = NuunAppearance.load(defaults)
        #expect(record == NuunAppearance.defaults)
        #expect(record.skin == "glass" && record.base.hex == "#FFBB5C" && record.mode == .light && record.era == .tinted)
        #expect(defaults.data(forKey: NuunAppearance.key) != nil)
    }

    @Test func theOldKeysAreMigratedOnce() {
        let defaults = store()
        defaults.set("dark", forKey: "appearance")
        defaults.set("terminal", forKey: "skin")
        defaults.set(0.55, forKey: "accentHue")
        defaults.set(0.8, forKey: "accentSaturation")
        defaults.set(0.6, forKey: "accentBrightness")
        defaults.set("original", forKey: "era")
        defaults.set("original", forKey: "icon")
        let record = NuunAppearance.load(defaults)
        #expect(record.mode == .dark && record.skin == "terminal" && record.era == .original && record.icon == .original)
        #expect(record.base.hex == ThemeColor.hsv(0.55, 0.8, 0.6).hex)
        // The old keys stay for an older build; later changes go to the record only.
        #expect(defaults.string(forKey: "skin") == "terminal")
        defaults.set("win9x", forKey: "skin")
        #expect(NuunAppearance.load(defaults).skin == "terminal")
    }

    @Test func aBadOldValueOnlyResetsItsOwnField() {
        let defaults = store()
        defaults.set("sepia", forKey: "appearance")
        defaults.set("aero", forKey: "skin")
        defaults.set("gothic", forKey: "era")
        defaults.set(0.3, forKey: "accentHue")
        let record = NuunAppearance.load(defaults)
        #expect(record.mode == .light && record.skin == "glass" && record.era == .tinted)
        #expect(record.base.hex == ThemeColor.hsv(0.3, NuunTheme.defaultSaturation, 1).hex)
    }

    @Test func anUpdateKeepsWhatItDoesNotTouch() {
        let defaults = store()
        defaults.set(Data(##"{"version":1,"skin":"gothic","base":"#D52B1E","mode":"system","future":{"a":1}}"##.utf8), forKey: NuunAppearance.key)
        NuunAppearance.update(defaults) { $0.mode = .dark }
        let record = NuunAppearance.load(defaults)
        #expect(record.skin == "gothic" && record.base.hex == "#D52B1E" && record.mode == .dark)
        #expect(record.unknown["future"] != nil)
    }

    @Test func commandLineNamesWinForTheRunOnly() {
        let saved = AppearanceRecord(data: Data(##"{"version":1,"skin":"gothic","base":"#D52B1E","mode":"dark"}"##.utf8), reading: NuunAppearance.reading)
        let run = NuunAppearance.withArguments(saved, ["skin": "win9x", "appearance": "light", "accentHue": "0.5"])
        #expect(run.skin == "win9x" && run.mode == .light)
        #expect(run.base.hsv.hue > 0.49 && run.base.hsv.hue < 0.51)
        #expect(NuunAppearance.withArguments(saved, ["skin": "aero"]).skin == "gothic")
        #expect(NuunAppearance.withArguments(saved, [:]) == saved)
    }
}
