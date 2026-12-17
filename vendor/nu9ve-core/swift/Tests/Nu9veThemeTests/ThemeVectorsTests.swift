import Foundation
import Testing
import Nu9veTheme

private struct ThemeVectors: Decodable {
    struct Case: Decodable {
        let skin: String
        let dark: Bool
        let base: String
        let resolvedDark: Bool
        let roles: [String: String]
    }

    let contract: String
    let cases: [Case]
}

@Test func pinnedThemeVectorsMatchAllRoles() throws {
    let vectorsURL = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("data/theme-vectors-v1.json")
    let vectors = try JSONDecoder().decode(ThemeVectors.self, from: Data(contentsOf: vectorsURL))
    #expect(vectors.contract == "nu9ve-theme-v1 §3")
    #expect(vectors.cases.count == 110)

    for vector in vectors.cases {
        let label = "skin=\(vector.skin) dark=\(vector.dark) base=\(vector.base)"
        let skin = try #require(ThemeSkin(rawValue: vector.skin), "\(label)")
        let base = try #require(ThemeColor(hex: vector.base), "\(label)")
        let roles = ThemeRoles(skin: skin, dark: vector.dark, base: base)
        let actual = [
            "canvas": roles.canvas.hex, "surface": roles.surface.hex, "raised": roles.raised.hex,
            "line": roles.line.hex, "ink": roles.ink.hex, "muted": roles.muted.hex,
            "accent": roles.accent.hex, "onAccent": roles.onAccent.hex, "accentText": roles.accentText.hex,
            "accentSoft": roles.accentSoft.hex, "danger": roles.danger.hex, "warning": roles.warning.hex,
            "success": roles.success.hex, "info": roles.info.hex, "warningSoft": roles.warningSoft.hex,
            "dangerSoft": roles.dangerSoft.hex, "infoSoft": roles.infoSoft.hex, "successSoft": roles.successSoft.hex
        ]
        #expect(roles.dark == vector.resolvedDark, "\(label)")
        #expect(Set(actual.keys) == Set(vector.roles.keys), "\(label)")
        for (role, expected) in vector.roles.sorted(by: { $0.key < $1.key }) {
            #expect(actual[role] == expected, "\(label) role=\(role)")
        }
    }
}

/// nu9ve-theme-v1 §2: on each banner background ink reads at 7:1 and its state at 4.5:1, in every vector.
@Test func bannerBackgroundsKeepTheirTextReadable() throws {
    for skin in ThemeSkin.allCases {
        for dark in [false, true] {
            for hex in ["#FFBB5C", "#D52B1E", "#8A99A8", "#7CC6E6", "#808080", "#FFFF00", "#0A0A0A", "#F5F5F5",
                        "#2F78D6", "#D66154", "#1D7A85"] {
                let roles = ThemeRoles(skin: skin, dark: dark, base: try #require(ThemeColor(hex: hex)))
                let label = "skin=\(skin) dark=\(dark) base=\(hex)"
                for (soft, state) in [(roles.dangerSoft, roles.danger), (roles.warningSoft, roles.warning),
                                      (roles.infoSoft, roles.info), (roles.successSoft, roles.success)] {
                    #expect(roles.ink.contrast(with: soft) >= 7, "\(label) ink on \(soft.hex)")
                    #expect(state.contrast(with: soft) >= 4.5, "\(label) \(state.hex) on \(soft.hex)")
                }
            }
        }
    }
}
