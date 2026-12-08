import Foundation
import Nu9veJSON

/// nu9ve-theme-v1 §4 «Modo»: light, dark or the system's.
public enum AppearanceMode: String, CaseIterable, Sendable, Identifiable {
    case light, dark, system

    public var id: String { rawValue }

    /// The option's name in Ajustes → Apariencia.
    public var title: String {
        switch self {
        case .light: "Claro"
        case .dark: "Oscuro"
        case .system: "Sistema"
        }
    }
}

/// nu9ve-theme-v1 §4 «Textura». `auto` is the skin's own. An app that does not draw one hides it in Apariencia,
/// but the record keeps it.
public enum AppearanceTexture: String, CaseIterable, Sendable, Identifiable {
    case auto, dither, smooth, flat

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .auto: "Automática"
        case .dither: "Dither"
        case .smooth: "Suave"
        case .flat: "Plana"
        }
    }
}

/// nu9ve-theme-v1 §4 «Tipografía». `auto` is the skin's own. Hidden, never dropped, where an app lacks one.
public enum AppearanceTypography: String, CaseIterable, Sendable, Identifiable {
    case auto, display, pixel, mono, system

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .auto: "Automática"
        case .display: "Display"
        case .pixel: "Pixel"
        case .mono: "Mono"
        case .system: "Sistema"
        }
    }
}

/// nu9ve-theme-v1 §4 «Formato guardado»: the person's Apariencia, version 1.
///
/// Read field by field: a missing, mistyped or unknown value takes that field's default and never resets the rest.
/// Keys the record does not know are kept and written back as they came, so an older app never erases what a
/// newer one saved. Written with sorted keys and canonical bytes (nu9ve-json-v1).
///
/// The skin and the color by default are the app's identity (§7), so reading always takes the app's
/// `AppearanceRecord.Reading`. Where the record lives (a file, a defaults key) is the app's too: this type only
/// turns bytes into a record and back.
public struct AppearanceRecord: Sendable, Equatable {
    /// The `version` it writes.
    public static let version = 1

    /// A catalog skin's id (`ThemeSkin.rawValue`) or one of the app's own skins.
    public var skin: String
    /// The user's color, saved as `#RRGGBB` in uppercase.
    public var base: ThemeColor
    public var mode: AppearanceMode
    public var contrast: ThemeContrast
    public var texture: AppearanceTexture
    public var typography: AppearanceTypography
    /// Only Macintosh and Windows 9x draw it. Without one saved, `tinted` (§5, 2026-11-26).
    public var era: ThemeEra
    /// nu9ve-icon-v1 §5.
    public var icon: AppIconStyle
    /// The app's domain options (§4 «Opciones de dominio»), saved under `app`. Each app validates its own.
    public var app: JSONObject
    /// What the record had that this version does not read, written back as it came.
    public var unknown: JSONObject

    /// The keys the record reads; every other one goes to `unknown`.
    public static let knownKeys: Set<String> = [
        "version", "skin", "base", "mode", "contrast", "texture", "typography", "era", "icon", "app"
    ]

    /// An app's defaults: its identity's skin and color, and everything else as §4 sets it.
    public init(skin: String, base: ThemeColor, mode: AppearanceMode = .system, contrast: ThemeContrast = .neutral,
                texture: AppearanceTexture = .auto, typography: AppearanceTypography = .auto, era: ThemeEra = .tinted,
                icon: AppIconStyle = .default, app: JSONObject = [:], unknown: JSONObject = [:]) {
        self.skin = skin
        self.base = base
        self.mode = mode
        self.contrast = contrast
        self.texture = texture
        self.typography = typography
        self.era = era
        self.icon = icon
        self.app = app
        self.unknown = unknown
    }

    /// What reading needs from the app: its defaults and the skins it offers.
    public struct Reading: Sendable, Equatable {
        /// What a missing or unknown field becomes.
        public var defaults: AppearanceRecord
        /// The skin ids the app offers; a saved skin outside them takes the default's. The default's is always in.
        public var skins: Set<String>

        /// `skins` defaults to the whole catalog (`ThemeSkin.allCases`).
        public init(defaults: AppearanceRecord, skins: some Sequence<String> = ThemeSkin.allCases.map(\.rawValue)) {
            self.defaults = defaults
            self.skins = Set(skins).union([defaults.skin])
        }

        /// The catalog skins the app offers, in its own order.
        public init(defaults: AppearanceRecord, skins: [ThemeSkin]) {
            self.init(defaults: defaults, skins: skins.map(\.rawValue))
        }
    }

    // MARK: Reading

    /// Reads saved bytes. Nil, text that is not JSON or JSON that is not an object give the defaults.
    public init(data: Data?, reading: Reading) {
        guard let data, let value = try? JSONValue(parsing: data) else {
            self = reading.defaults
            return
        }
        self.init(json: value, reading: reading)
    }

    /// Reads a parsed record, field by field.
    public init(json: JSONValue?, reading: Reading) {
        let fallback = reading.defaults
        guard case .object(let fields)? = json else {
            self = fallback
            return
        }
        func text(_ key: String) -> String? { fields[key]?.stringValue }
        skin = text("skin").flatMap { reading.skins.contains($0) ? $0 : nil } ?? fallback.skin
        base = text("base").flatMap(ThemeColor.init(hex:)) ?? fallback.base
        mode = text("mode").flatMap(AppearanceMode.init(rawValue:)) ?? fallback.mode
        contrast = text("contrast").flatMap(ThemeContrast.init(rawValue:)) ?? fallback.contrast
        texture = text("texture").flatMap(AppearanceTexture.init(rawValue:)) ?? fallback.texture
        typography = text("typography").flatMap(AppearanceTypography.init(rawValue:)) ?? fallback.typography
        era = text("era").flatMap(ThemeEra.init(rawValue:)) ?? fallback.era
        icon = text("icon").flatMap(AppIconStyle.init(rawValue:)) ?? fallback.icon
        // A domain option missing from the saved `app` keeps the app's default; the app validates the values.
        var app = fallback.app
        for (key, value) in fields["app"]?.objectValue ?? [:] { app[key] = value }
        self.app = app
        var unknown = JSONObject()
        for (key, value) in fields where !Self.knownKeys.contains(key) { unknown[key] = value }
        self.unknown = unknown
    }

    // MARK: Writing

    /// The record as JSON: version 1, every field it reads, `app` when it has options, and the unknown keys.
    public var json: JSONValue {
        var fields = unknown
        fields["version"] = .int(Self.version)
        fields["skin"] = .string(skin)
        fields["base"] = .string(base.hex)
        fields["mode"] = .string(mode.rawValue)
        fields["contrast"] = .string(contrast.rawValue)
        fields["texture"] = .string(texture.rawValue)
        fields["typography"] = .string(typography.rawValue)
        fields["era"] = .string(era.rawValue)
        fields["icon"] = .string(icon.id)
        if !app.isEmpty { fields["app"] = .object(app) }
        return .object(fields)
    }

    /// The bytes to save: canonical JSON, keys sorted (nu9ve-json-v1).
    public var data: Data { json.canonicalData }

    /// Restablecer (§4): exactly the defaults, keeping only the keys this version does not read.
    public func reset(to defaults: AppearanceRecord) -> AppearanceRecord {
        var record = defaults
        record.unknown = unknown
        return record
    }

    // MARK: Roles

    /// The catalog skin, or nil for one of the app's own (which builds its roles with `ThemeRoles(dark:base:surfaces:)`).
    public var catalogSkin: ThemeSkin? { ThemeSkin(rawValue: skin) }

    /// Whether to draw dark, with `systemDark` standing for the system's mode. A skin that fixes its mode wins; in
    /// Sistema a skin may start in its own (§5: a tinted Macintosh starts light). Claro and Oscuro choose.
    /// An app's own skin follows the mode; one that fixes its own mode says so itself.
    public func isDark(systemDark: Bool) -> Bool {
        if let forced = catalogSkin?.forcedDark(era: era) { return forced }
        switch mode {
        case .system: return catalogSkin?.defaultDark(era: era) ?? systemDark
        case .light: return false
        case .dark: return true
        }
    }

    /// True when the window can stay on the system's appearance: Sistema, with a skin that takes the system's mode.
    public var followsSystem: Bool { mode == .system && catalogSkin?.defaultDark(era: era) == nil }

    /// The contrast to draw: Alto while the system asks for more contrast (§8), else the chosen one if the skin
    /// draws it (`ThemeContrast.effective`). An app's own skin draws every level.
    public func effectiveContrast(increaseContrast: Bool) -> ThemeContrast {
        guard let catalogSkin else { return increaseContrast ? .high : contrast }
        return ThemeContrast.effective(contrast, skin: catalogSkin, increaseContrast: increaseContrast)
    }

    /// The roles of a catalog skin for this record; nil for an app's own skin.
    public func roles(systemDark: Bool, increaseContrast: Bool = false) -> ThemeRoles? {
        guard let catalogSkin else { return nil }
        return ThemeRoles(skin: catalogSkin, dark: isDark(systemDark: systemDark), base: base, era: era,
                          contrast: effectiveContrast(increaseContrast: increaseContrast))
    }
}

// MARK: Codable

extension CodingUserInfoKey {
    /// The `AppearanceRecord.Reading` a decoder needs in its `userInfo` to decode an `AppearanceRecord`.
    public static let appearanceReading = CodingUserInfoKey(rawValue: "nu9ve.theme.appearanceReading")!
}

extension AppearanceRecord: Codable {
    /// Decodes leniently, as `init(json:reading:)`. The decoder's `userInfo[.appearanceReading]` carries the app's
    /// `Reading`: the core has no skin or color of its own to fall back to. A value that is not an object gives the
    /// defaults. Numbers in unknown keys pass through `Decoder`, so `1.0` may come back as `1`: to keep them exact,
    /// read the bytes with `init(data:reading:)`.
    public init(from decoder: any Decoder) throws {
        guard let reading = decoder.userInfo[.appearanceReading] as? Reading else {
            throw DecodingError.dataCorrupted(DecodingError.Context(
                codingPath: decoder.codingPath,
                debugDescription: "AppearanceRecord needs the app's Reading in userInfo[.appearanceReading]"))
        }
        self.init(json: (try? AnyJSON(from: decoder))?.value, reading: reading)
    }

    public func encode(to encoder: any Encoder) throws {
        try AnyJSON(value: json).encode(to: encoder)
    }
}

/// A `JSONValue` through `Codable`.
private struct AnyJSON: Codable {
    let value: JSONValue

    init(value: JSONValue) { self.value = value }

    init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() { value = .null }
        else if let flag = try? container.decode(Bool.self) { value = .bool(flag) }
        else if let number = try? container.decode(Int64.self) { value = .int64(number) }
        else if let number = try? container.decode(UInt64.self) { value = .uint64(number) }
        else if let number = try? container.decode(Double.self), let double = JSONValue.double(number) { value = double }
        else if let text = try? container.decode(String.self) { value = .string(text) }
        else if let items = try? container.decode([AnyJSON].self) { value = .array(items.map(\.value)) }
        else {
            let members = try container.decode([String: AnyJSON].self)
            value = .object(JSONObject(members.map { ($0.key, $0.value.value) }))
        }
    }

    func encode(to encoder: any Encoder) throws {
        switch value {
        case .null:
            var container = encoder.singleValueContainer()
            try container.encodeNil()
        case .bool(let flag):
            var container = encoder.singleValueContainer()
            try container.encode(flag)
        case .number(let number):
            var container = encoder.singleValueContainer()
            if let int = number.int64 { try container.encode(int) }
            else if let uint = number.uint64 { try container.encode(uint) }
            else { try container.encode(number.double) }
        case .string(let text):
            var container = encoder.singleValueContainer()
            try container.encode(text)
        case .array(let items):
            var container = encoder.unkeyedContainer()
            for item in items { try container.encode(AnyJSON(value: item)) }
        case .object(let object):
            var container = encoder.container(keyedBy: Key.self)
            for (key, member) in object.sortedMembers { try container.encode(AnyJSON(value: member), forKey: Key(key)) }
        }
    }

    private struct Key: CodingKey {
        let stringValue: String
        var intValue: Int? { nil }
        init(_ string: String) { stringValue = string }
        init?(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }
}
