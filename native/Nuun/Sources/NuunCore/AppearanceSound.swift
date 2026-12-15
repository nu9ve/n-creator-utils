import Foundation
import Nu9veJSON
import Nu9veSound
import Nu9veTheme

/// nu9ve-sound-v1 §7: the sound settings live in the Appearance record, as its `sound` object (theme §4), so they
/// survive reinstalling like the rest of the look. The record keeps `sound` among the keys it does not read
/// (`unknown`), so an older build writes it back untouched.
public extension NuunAppearance {
    static let soundKey = "sound"

    /// The settings in the record; missing or unreadable, the defaults (on, 60 %, quiet everything while recording).
    static func sound(_ record: AppearanceRecord) -> SoundSettings {
        guard let value = record.unknown[soundKey] else { return .default }
        return SoundSettings(data: value.canonicalData)
    }

    /// The record with these settings in `sound`, field by field as `SoundSettings.data` writes them.
    static func setting(_ sound: SoundSettings, in record: AppearanceRecord) -> AppearanceRecord {
        var next = record
        next.unknown[soundKey] = try? Nu9veJSON.JSONValue(parsing: sound.data)
        return next
    }
}
