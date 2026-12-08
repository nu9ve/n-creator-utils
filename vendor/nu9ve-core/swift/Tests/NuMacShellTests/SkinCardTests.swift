#if os(macOS)
import AppKit
import Nu9veTheme
import NuMacShell
import SwiftUI
import Testing

@Suite("Skin card")
@MainActor
struct SkinCardTests {
    private let base = ThemeColor(0.2, 0.4, 0.9)

    @Test func catalogLookFollowsTheSkin() {
        let terminal = SkinCardLook(skin: .terminal, roles: ThemeRoles(skin: .terminal, dark: true, base: base))
        let glass = SkinCardLook(skin: .glass, roles: ThemeRoles(skin: .glass, dark: false, base: base))
        #expect(terminal.scanlines)
        #expect(!glass.scanlines)
        let own = Font.system(size: 15, weight: .heavy)
        #expect(SkinCardLook(skin: .glass, roles: ThemeRoles(skin: .glass, dark: false, base: base), titleFont: own).titleFont == own)
        #expect(SkinCardLook.titleFont(for: .classicMac) == .custom("Silom", size: 15))
    }

    @Test func rendersEverySkinAtTheGridWidth() throws {
        for skin in ThemeSkin.allCases {
            for selected in [false, true] {
                let roles = ThemeRoles(skin: skin, dark: false, base: base)
                let card = SkinCard("Skin", skin: skin, roles: roles, selected: selected, summary: "Resumen") {}
                    .environment(\.skinSurface, SkinSurface(skin: .glass, roles: ThemeRoles(skin: .glass, dark: false, base: base)))
                    .frame(width: 150)
                let image = try #require(ImageRenderer(content: card).nsImage)
                #expect(image.size.width == 150)
                // The strip, the name and the samples, with their padding.
                #expect(image.size.height > SkinCard<SkinCardStrip, EmptyView>.stripHeight + 30)
                #expect(image.size.height < 120)
            }
        }
    }

    @Test func rendersAnAppSkinWithItsStripAndAccessory() throws {
        let look = SkinCardLook(canvas: .white, ink: .black, muted: .gray, accent: .red, onAccent: .white,
                                accentSoft: .pink, panel: AnyShape(Rectangle()), swatch: AnyShape(Capsule()))
        let card = SkinCard("Propio", look: look, selected: true, action: {}) {
            Color.black
        } accessory: {
            Rectangle().fill(.gray).frame(width: 16, height: 12)
        }
        .frame(width: 140)
        let image = try #require(ImageRenderer(content: card).nsImage)
        #expect(image.size.width == 140)
    }
}
#endif
