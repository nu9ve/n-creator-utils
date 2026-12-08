import Nu9veTheme
import Testing

private let bases = ["#2F5BD3", "#FFBB5C", "#D52B1E", "#8A99A8", "#7CC6E6", "#808080", "#FFFF00", "#0A0A0A",
                     "#F5F5F5", "#D66154", "#1D7A85"]

/// §3: skins × colors × modes × contrasts, every level a skin draws keeps the contrast rules of §2.
@Test func everyContrastLevelKeepsTheContrastRules() throws {
    for skin in ThemeSkin.allCases {
        for era in ThemeEra.allCases {
            for dark in [false, true] {
                for hex in bases {
                    for contrast in ThemeContrast.levels(for: skin) {
                        let label = "\(skin) \(era) dark=\(dark) \(hex) \(contrast)"
                        let roles = ThemeRoles(skin: skin, dark: dark, base: try #require(ThemeColor(hex: hex)), era: era,
                                               contrast: contrast)
                        for background in [roles.canvas, roles.surface, roles.raised] {
                            #expect(roles.ink.contrast(with: background) >= 7, "\(label) ink on \(background.hex)")
                            #expect(roles.muted.contrast(with: background) >= 4.5, "\(label) muted")
                            #expect(roles.accentText.contrast(with: background) >= 4.5, "\(label) accentText")
                        }
                        #expect(roles.ink.contrast(with: roles.accentSoft) >= 7, "\(label) ink on accentSoft")
                        #expect(roles.onAccent.contrast(with: roles.accent) >= 4.5
                            || roles.accent.contrast(with: .black) < 4.5 && roles.accent.contrast(with: .white) < 4.5,
                            "\(label) onAccent")
                    }
                }
            }
        }
    }
}

@Test func neutralIsTheSkinAsItIs() throws {
    let base = try #require(ThemeColor(hex: "#2F5BD3"))
    for skin in ThemeSkin.allCases {
        for dark in [false, true] {
            #expect(ThemeRoles(skin: skin, dark: dark, base: base, contrast: .neutral)
                == ThemeRoles(skin: skin, dark: dark, base: base))
        }
    }
}

@Test func highUsesPureInkAndTonalCarriesTheColor() throws {
    let base = try #require(ThemeColor(hex: "#2F5BD3"))
    let neutral = ThemeRoles(skin: .glass, dark: false, base: base)
    let high = ThemeRoles(skin: .glass, dark: false, base: base, contrast: .high)
    let tonal = ThemeRoles(skin: .glass, dark: false, base: base, contrast: .tonal)
    #expect(high.ink == .black)
    #expect(high.surface.contrast(with: .black) >= neutral.surface.contrast(with: .black))
    #expect(tonal.surface != neutral.surface)
    #expect(ThemeRoles(skin: .glass, dark: true, base: base, contrast: .high).ink == .white)
}

@Test func aSkinWithoutTonalFallsBackToNeutralAndTheSystemAsksForHigh() {
    #expect(ThemeContrast.levels(for: .glass) == [.neutral, .tonal, .high])
    #expect(ThemeContrast.levels(for: .terminal) == [.neutral, .high])
    #expect(ThemeContrast.effective(.tonal, skin: .terminal, increaseContrast: false) == .neutral)
    #expect(ThemeContrast.effective(.tonal, skin: .glass, increaseContrast: false) == .tonal)
    #expect(ThemeContrast.effective(.neutral, skin: .win9x, increaseContrast: true) == .high)
    #expect(ThemeContrast.allCases.map(\.title) == ["Neutro", "Tonal", "Alto"])
    #expect(ThemeContrast.allCases.map(\.surfaceTint) == [0.03, 0.16, 0])
}
