#if os(macOS)
import AppKit
import Nu9veSound
import Nu9veTheme

/// The skin the window shows and the voice it sounds in (nu9ve-sound-v1 §3).
public struct SoundLook: Equatable, Sendable {
    /// The skin's id: when it changes, `shift` sounds in the new voice.
    public var skin: String
    /// nil: the skin has no voice, and the app stays quiet with it.
    public var voice: SoundTheme?

    public init(skin: String, voice: SoundTheme?) {
        self.skin = skin
        self.voice = voice
    }
}

/// Where an app keeps its sound settings and its look: what `AppSounds` needs from it.
///
/// `appearance(load:save:)` for an app that saves an `AppearanceRecord`, `stored(key:in:look:)` for one that keeps the
/// `sound` object by itself, and the memberwise initializer for a store in memory.
@MainActor
public struct SoundSource {
    public var settings: () -> SoundSettings
    /// Saves at once, durably (§7).
    public var save: (SoundSettings) -> Void
    /// Asked at every sound, so a window that turned dark sounds dark.
    public var look: () -> SoundLook
    /// The settings or the look live in `UserDefaults`: `AppSounds` reads them again when any defaults change. An app
    /// that keeps them elsewhere calls `AppSounds.changed()`.
    public var followsDefaults: Bool

    public init(settings: @escaping () -> SoundSettings, save: @escaping (SoundSettings) -> Void,
                look: @escaping () -> SoundLook, followsDefaults: Bool = false) {
        self.settings = settings
        self.save = save
        self.look = look
        self.followsDefaults = followsDefaults
    }

    /// The `sound` object of the app's Appearance record (§7). `voice` gives a skin of the app's own its voice; by
    /// default, the catalog's.
    public static func appearance(load: @escaping () -> AppearanceRecord, save: @escaping (AppearanceRecord) -> Void,
                                  voice: @escaping (AppearanceRecord, _ systemDark: Bool) -> SoundTheme? = { $0.voice(systemDark: $1) },
                                  followsDefaults: Bool = true) -> SoundSource {
        SoundSource(
            settings: { load().sound },
            save: { settings in
                var record = load()
                record.sound = settings
                save(record)
            },
            look: {
                let record = load()
                return SoundLook(skin: record.skin, voice: voice(record, systemDark))
            },
            followsDefaults: followsDefaults)
    }

    /// The `sound` object alone (`SoundSettings.data`) under a defaults key.
    public static func stored(key: String, in defaults: UserDefaults, look: @escaping () -> SoundLook) -> SoundSource {
        SoundSource(settings: { defaults.data(forKey: key).map(SoundSettings.init(data:)) ?? .default },
                    save: { defaults.set($0.data, forKey: key) }, look: look, followsDefaults: true)
    }

    /// Whether the app draws dark now, as the system or `NSApp.appearance` says.
    public static var systemDark: Bool {
        NSApplication.shared.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    }
}
#endif
