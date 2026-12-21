import Foundation
import Nu9veJSON
import Nu9veSound
import Nu9veTheme

extension AppearanceRecord {
    /// The record's key for the sound settings (nu9ve-sound-v1 §7).
    public static let soundKey = "sound"

    /// The sound settings of the record. `AppearanceRecord` keeps `sound` among the keys it does not read (`unknown`),
    /// so it survives an older build and `reset(to:)`: the sounds are a choice of their own. Missing or unreadable,
    /// the defaults, field by field.
    ///
    /// Writing keeps the fields of `sound` this version does not know.
    public var sound: SoundSettings {
        get {
            guard let value = unknown[Self.soundKey] else { return .default }
            return SoundSettings(data: value.canonicalData)
        }
        set {
            guard let fields = (try? JSONValue(parsing: newValue.data))?.objectValue else { return }
            var object = unknown[Self.soundKey]?.objectValue ?? JSONObject()
            for (key, value) in fields { object[key] = value }
            unknown[Self.soundKey] = .object(object)
        }
    }

    /// §3: the voice of the record's skin, light or dark as the window shows it. nil for a skin with no voice, an
    /// app's own among them: the app gives it one in its `SoundSource`.
    public func voice(systemDark: Bool) -> SoundTheme? {
        SoundTheme.forSkin(skin, dark: isDark(systemDark: systemDark))
    }
}
