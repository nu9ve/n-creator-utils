import Nu9vePeriod
import Nu9veTheme
import SwiftUI
import Testing

@Suite("Skin controls")
struct SkinControlsTests {
    private let base = ThemeColor(0.2, 0.4, 0.9)

    private func color(_ c: ThemeColor) -> Color { Color(.sRGB, red: c.red, green: c.green, blue: c.blue, opacity: 1) }

    @Test func colorsComeFromTheSkinAndItsRoles() {
        for skin in ThemeSkin.allCases {
            for dark in [false, true] {
                let roles = ThemeRoles(skin: skin, dark: dark, base: base)
                let colors = SkinControlColors(skin: skin, roles: roles)
                let opacity = roles.dark ? skin.lineOpacity.dark : skin.lineOpacity.light
                #expect(colors.skin == skin)
                #expect(colors.controlRadius == skin.controlRadius)
                #expect(colors.line == color(roles.line).opacity(opacity))
                #expect(colors.accent == color(roles.accent))
                #expect(colors.onAccent == color(roles.onAccent))
                #expect(colors.danger == color(roles.danger))
                #expect(colors.bevel == Win9xBevel.Palette(roles))
            }
        }
    }

    @Test func smallButtonsTakeLessPadding() {
        #expect(SkinControlColors.buttonPadding(small: true) == EdgeInsets(top: 3, leading: 8, bottom: 3, trailing: 8))
        #expect(SkinControlColors.buttonPadding(small: false) == EdgeInsets(top: 5, leading: 11, bottom: 5, trailing: 11))
    }

    @MainActor
    @Test func buttonsAndFieldsRenderInEverySkin() throws {
        for skin in ThemeSkin.allCases {
            let colors = SkinControlColors(skin: skin, roles: ThemeRoles(skin: skin, dark: false, base: base))
            let view = VStack(spacing: 4) {
                Button("Guardar") {}.buttonStyle(Nu9veButtonStyle(prominent: true))
                Button("Cancelar") {}.buttonStyle(Nu9veButtonStyle())
                Button("Borrar", role: .destructive) {}.buttonStyle(Nu9veButtonStyle()).controlSize(.small)
                TextField("Buscar", text: .constant("")).textFieldStyle(Nu9veTextFieldStyle())
            }
            .frame(width: 200)
            .environment(\.skinControls, colors)
            let image = try #require(ImageRenderer(content: view).cgImage)
            let scale = ImageRenderer(content: view).scale
            #expect(image.width == Int(200 * scale))
            #expect(image.height > Int(60 * scale))
        }
    }

    @MainActor
    @Test func aButtonIsAsTallAsItsTextAndPadding() throws {
        let label = Text(verbatim: "Aa").font(.system(size: 12))
        let bare = try #require(ImageRenderer(content: label).cgImage)
        let styled = try #require(ImageRenderer(content: Button {} label: { label }.buttonStyle(Nu9veButtonStyle())).cgImage)
        let scale = ImageRenderer(content: label).scale
        // Glass: 5 pt above and below the label.
        #expect(styled.height == bare.height + Int(10 * scale))
    }
}
