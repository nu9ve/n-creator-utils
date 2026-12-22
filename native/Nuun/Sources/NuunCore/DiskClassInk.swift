import Nu9veTheme

/// The color of a disk class (Sólo aquí, Probable, En respaldo, Video…) as text or as an icon.
///
/// The system's yellow, green and orange are fills: as text on the light skins they stayed under 2:1 (21 dic 2026,
/// the screen catalog). Here each class keeps its hue and moves toward the ink until it reads, once for every skin.
public enum DiskClassInk {
    /// The system's hue of each class with one; the rest (unknown, mixed, derived, other) are neutral.
    static let hues: [String: String] = [
        "only_here": "#FF9500", "probable": "#FFCC00", "verified": "#34C759", "backup": "#007AFF", "video": "#007AFF",
        "raw_image": "#5856D6", "image": "#30B0C7", "audio": "#FF2D55", "capture": "#AF52DE", "editable": "#00C7BE",
    ]
    /// How much of the hue tints a tile of the treemap.
    static let tileTint = 0.28

    /// What the text can sit on: the skin's surfaces and the class's own tile.
    static func backgrounds(_ key: String, roles: ThemeRoles) -> [ThemeColor] {
        let tile = hues[key].flatMap(ThemeColor.init(hex:)) ?? ThemeColor(hex: "#8E8E93")!
        return [roles.canvas, roles.surface, roles.raised, roles.surface.mixed(with: tile, amount: tileTint)]
    }

    /// At least 4.5:1 on all of them.
    public static func text(_ key: String, roles: ThemeRoles) -> ThemeColor {
        (hues[key].flatMap(ThemeColor.init(hex:)) ?? roles.muted).readable(on: backgrounds(key, roles: roles))
    }
}
