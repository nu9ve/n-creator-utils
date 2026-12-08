import Foundation
import Nu9veTheme

/// nüün's Apariencia as the suite's record (nu9ve-theme-v1 §4 «Formato guardado», `AppearanceRecord` of the core),
/// in one defaults key. Until 2026-12-08 it was six loose keys: `appearance`, `skin`, `accentHue`,
/// `accentSaturation`, `accentBrightness` and `era`, plus `icon`. `load` reads the record; the first time there is
/// none it builds it from those keys (§4 «Debe: migrar las claves actuales … sin perder la elección del usuario»)
/// and saves it. The old keys are left as they were, so an older build still opens with the same look.
public enum NuunAppearance {
    /// Where the record lives: canonical JSON bytes (nu9ve-json-v1).
    public static let key = "appearance.v1"

    /// nüün's identity (§7): Cristal, amber `#FFBB5C`, light, «Con tu color» and the Bender icon.
    public static let defaults = AppearanceRecord(
        skin: ThemeSkin.glass.rawValue,
        // As it saves: the same color as `NuunTheme.defaultHue`/`defaultSaturation` at full value, read from hex.
        base: ThemeColor(hex: "#FFBB5C") ?? .hsv(NuunTheme.defaultHue, NuunTheme.defaultSaturation, 1),
        mode: .light, era: .tinted, icon: .default)

    public static let reading = AppearanceRecord.Reading(defaults: defaults, skins: ThemeSkin.allCases)

    /// The saved record; the first time, the one migrated from the old keys, saved right away.
    public static func load(_ store: UserDefaults = .standard) -> AppearanceRecord {
        if let data = store.data(forKey: key) { return AppearanceRecord(data: data, reading: reading) }
        let record = migrated(store)
        save(record, store)
        // As it will read from now on: the color saved as #RRGGBB.
        return AppearanceRecord(data: record.data, reading: reading)
    }

    /// The record in saved bytes, for a view that observes the key. Empty bytes (nothing saved yet, before the
    /// launch migrated) read the old keys without writing.
    public static func record(_ data: Data, store: UserDefaults = .standard) -> AppearanceRecord {
        data.isEmpty ? AppearanceRecord(data: migrated(store).data, reading: reading) : AppearanceRecord(data: data, reading: reading)
    }

    public static func save(_ record: AppearanceRecord, _ store: UserDefaults = .standard) {
        store.set(record.data, forKey: key)
    }

    /// Changes one thing and saves; the rest, unknown keys included, stays as it was.
    public static func update(_ store: UserDefaults = .standard, _ change: (inout AppearanceRecord) -> Void) {
        var record = load(store)
        change(&record)
        save(record, store)
    }

    /// The record the old keys describe. A missing or unknown value takes nüün's default for that field only.
    public static func migrated(_ store: UserDefaults) -> AppearanceRecord {
        var record = defaults
        if let mode = store.string(forKey: "appearance").flatMap(AppearanceMode.init(rawValue:)) { record.mode = mode }
        if let skin = store.string(forKey: "skin"), reading.skins.contains(skin) { record.skin = skin }
        let hue = store.object(forKey: "accentHue") as? Double
        let saturation = store.object(forKey: "accentSaturation") as? Double
        let brightness = store.object(forKey: "accentBrightness") as? Double
        if hue != nil || saturation != nil || brightness != nil {
            record.base = .hsv(hue ?? NuunTheme.defaultHue, saturation ?? NuunTheme.defaultSaturation, brightness ?? 1)
        }
        if let era = store.string(forKey: "era").flatMap(ThemeEra.init(rawValue:)) { record.era = era }
        if let icon = store.string(forKey: "icon").flatMap(AppIconStyle.init(rawValue:)) { record.icon = icon }
        return record
    }
}
