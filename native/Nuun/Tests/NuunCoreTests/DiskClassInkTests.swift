import Testing
@testable import NuunCore
import Nu9veTheme

private let classes = ["only_here", "probable", "unknown", "verified", "derived", "backup", "mixed", "video", "raw_image", "image",
                       "audio", "capture", "editable", "other"]

/// Every class reads on every surface of every skin, in both eras and with every preset; the system's own yellow did not.
@Test(arguments: ThemeSkin.allCases, [false, true]) func diskClassesRead(skin: ThemeSkin, dark: Bool) {
    for preset in NuunTheme.presets {
        for era in [ThemeEra.original, .tinted] {
            let roles = ThemeRoles(skin: skin, dark: dark, base: preset.color, era: era)
            for key in classes {
                let ink = DiskClassInk.text(key, roles: roles)
                for background in DiskClassInk.backgrounds(key, roles: roles) {
                    #expect(ink.contrast(with: background) >= 4.49, "\(skin) dark=\(dark) \(era) \(preset.hex) \(key)")
                }
            }
        }
    }
}

@Test func diskClassesKeepTheirHue() {
    let light = ThemeRoles(skin: .win9x, dark: false, base: NuunTheme.presets[0].color)
    let yellow = ThemeColor(hex: "#FFCC00")!
    #expect(yellow.contrast(with: light.canvas) < 2)
    for (key, hex) in DiskClassInk.hues {
        // Only lighter or darker: mixing with black or white moves the hue very little.
        let hue = ThemeColor(hex: hex)!.hsv.hue, shown = DiskClassInk.text(key, roles: light).hsv.hue
        #expect(min(abs(hue - shown), 1 - abs(hue - shown)) < 0.02, "\(key)")
    }
}
