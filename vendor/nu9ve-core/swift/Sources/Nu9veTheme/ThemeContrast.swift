/// nu9ve-theme-v1 §3 and §4: the Contraste setting. Neutro is the skin as it is; Tonal carries more of the user's
/// color in the surfaces; Alto deepens them toward the mode's pole and uses pure ink. «Aumentar contraste» of the
/// system counts as Alto (§8).
public enum ThemeContrast: String, CaseIterable, Sendable, Identifiable {
    case neutral, tonal, high

    public var id: String { rawValue }

    /// The name in Ajustes → Apariencia (§4).
    public var title: String {
        switch self {
        case .neutral: "Neutro"
        case .tonal: "Tonal"
        case .high: "Alto"
        }
    }

    /// How much of the user's color an app's own skin mixes into its neutrals (§3: 3 %, 16 %, none for Alto, which
    /// also deepens them). The core's skins already carry their own share of the color and use `ThemeRoles(…contrast:)`.
    public var surfaceTint: Double {
        switch self {
        case .neutral: 0.03
        case .tonal: 0.16
        case .high: 0
        }
    }

    /// The levels a core skin draws: Tonal only on Cristal, the one core skin whose surfaces carry the color.
    /// The others keep their period or material and offer Neutro and Alto.
    public static func levels(for skin: ThemeSkin) -> [Self] {
        skin == .glass ? allCases : [.neutral, .high]
    }

    /// The level to draw: Alto when the system asks for more contrast, the chosen one when the skin draws it,
    /// Neutro otherwise.
    public static func effective(_ chosen: Self, skin: ThemeSkin, increaseContrast: Bool) -> Self {
        if increaseContrast { return .high }
        return levels(for: skin).contains(chosen) ? chosen : .neutral
    }
}

extension ThemeRoles {
    /// The roles of a core skin at a contrast level. `.neutral` is exactly `ThemeRoles(skin:dark:base:era:)`, so
    /// the pinned vectors do not move.
    public init(skin: ThemeSkin, dark requested: Bool, base: ThemeColor, era: ThemeEra = .original,
                contrast: ThemeContrast) {
        let level = ThemeContrast.effective(contrast, skin: skin, increaseContrast: false)
        guard level != .neutral else {
            self.init(skin: skin, dark: requested, base: base, era: era)
            return
        }
        let dark = skin.forcedDark(era: era) ?? requested
        var surfaces = ThemeSurfaces(skin: skin, dark: dark, base: base, era: era)
        let pole = dark ? ThemeColor.black : ThemeColor.white
        let ink = dark ? ThemeColor.white : ThemeColor.black
        if level == .tonal {
            let tint = ThemeContrast.tonal.surfaceTint
            surfaces.canvas = surfaces.canvas.mixed(with: base, amount: tint)
            surfaces.surface = surfaces.surface.mixed(with: base, amount: tint)
            surfaces.raised = surfaces.raised.mixed(with: base, amount: tint)
            self.init(dark: dark, base: base, surfaces: surfaces)
            return
        }
        if skin == .glass {
            surfaces.canvas = surfaces.canvas.mixed(with: pole, amount: 0.5)
            surfaces.surface = surfaces.surface.mixed(with: pole, amount: 0.45)
            surfaces.raised = surfaces.raised.mixed(with: pole, amount: 0.4)
            surfaces.line = surfaces.line.mixed(with: ink, amount: 0.35)
        }
        surfaces.preferredInk = ink
        self.init(dark: dark, base: base, surfaces: surfaces, mutedInkMix: 0.82, accentSoftMix: 0.26, accentSoftStep: 0.02)
    }
}
