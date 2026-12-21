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

    @Test func bannerRolesTakeTheirThemeRoles() {
        for skin in ThemeSkin.allCases {
            for era in ThemeEra.allCases {
                for dark in [false, true] {
                    let roles = ThemeRoles(skin: skin, dark: dark, base: base, era: era)
                    let colors = SkinControlColors(skin: skin, roles: roles)
                    #expect(Nu9veBannerRole.danger.colors(in: colors) == (color(roles.danger), color(roles.dangerSoft)))
                    #expect(Nu9veBannerRole.warning.colors(in: colors) == (color(roles.warning), color(roles.warningSoft)))
                    #expect(Nu9veBannerRole.info.colors(in: colors) == (color(roles.info), color(roles.infoSoft)))
                    #expect(Nu9veBannerRole.success.colors(in: colors) == (color(roles.success), color(roles.successSoft)))
                    #expect(Nu9veBannerRole.loading.colors(in: colors) == (color(roles.muted), color(roles.raised)))
                    #expect(colors.muted == color(roles.muted))
                }
            }
        }
        // Not by color alone: each role has its own shape.
        #expect(Set(Nu9veBannerRole.allCases.map(\.symbol)).count == Nu9veBannerRole.allCases.count)
        #expect(Nu9veBannerRole.success.symbol == "checkmark.circle.fill")
    }

    @Test func aSkinOfItsOwnStillHasASuccessBanner() {
        let colors = SkinControlColors(skin: .glass, canvas: .white, surface: .gray, raised: .white, line: .gray,
                                       ink: .black, accent: .blue, onAccent: .white, accentText: .teal, danger: .red,
                                       controlRadius: 6)
        #expect(Nu9veBannerRole.success.colors(in: colors) == (Color.teal, Color.gray))
    }

    @MainActor
    @Test func bannersRenderInEverySkin() throws {
        for skin in ThemeSkin.allCases {
            let colors = SkinControlColors(skin: skin, roles: ThemeRoles(skin: skin, dark: true, base: base))
            let view = VStack(spacing: 4) {
                Nu9veBanner(.danger, message: "No se pudo copiar: el disco está lleno.",
                            action: Nu9veInlineAction("Reintentar") {}, onClose: {})
                Nu9veBanner(.warning, message: "Quedan 3 GB.")
                Nu9veBanner(.info, message: "Hay una versión nueva.", onClose: {})
                Nu9veBanner(.success, message: "Copiado.", onClose: {})
                Nu9veBanner(.loading, message: "Leyendo las miniaturas…")
            }
            .frame(width: 320)
            .environment(\.skinControls, colors)
            let image = try #require(ImageRenderer(content: view).cgImage)
            let scale = ImageRenderer(content: view).scale
            #expect(image.width == Int(320 * scale))
            #expect(image.height > Int(120 * scale))
        }
    }

    @MainActor
    @Test func sectionHeadersAndEmptyStatesRenderInEverySkin() throws {
        for skin in ThemeSkin.allCases {
            let colors = SkinControlColors(skin: skin, roles: ThemeRoles(skin: skin, dark: false, base: base))
            let view = VStack(spacing: 4) {
                Nu9veSectionHeader("Discos", count: 3, loading: true) { Button("Añadir") {}.buttonStyle(Nu9veButtonStyle()) }
                Nu9veSectionHeader(verbatim: "Proyecto Ñandú")
                Nu9veEmptyState("Sin discos", systemImage: "externaldrive", action: Nu9veInlineAction("Registrar") {}, compact: true)
                Nu9veEmptyState("Lo que respaldes aparecerá aquí.", systemImage: "square.stack").frame(height: 140)
            }
            .frame(width: 320)
            .environment(\.skinControls, colors)
            let renderer = ImageRenderer(content: view)
            let image = try #require(renderer.cgImage)
            #expect(image.width == Int(320 * renderer.scale))
            #expect(image.height > Int(200 * renderer.scale))
        }
    }

    /// The height in points of a view 300 pt wide.
    @MainActor
    private func height(_ view: some View, skin: ThemeSkin = .glass) throws -> Double {
        let colors = SkinControlColors(skin: skin, roles: ThemeRoles(skin: skin, dark: false, base: base))
        let renderer = ImageRenderer(content: view.frame(width: 300).environment(\.skinControls, colors))
        return Double(try #require(renderer.cgImage).height) / renderer.scale
    }

    @MainActor
    @Test func aSubtitleAddsItsLinesUnderTheHeaderInEverySkin() throws {
        for skin in ThemeSkin.allCases {
            let bare = try height(Nu9veSectionHeader("Salida", count: 2), skin: skin)
            let noted = try height(Nu9veSectionHeader("Salida", count: 2, subtitle: "Lo que sale."), skin: skin)
            let long = try height(Nu9veSectionHeader(verbatim: "Salida", count: 2, subtitle: String(repeating: "Lo que sale. ", count: 12)),
                                  skin: skin)
            #expect(noted > bare + 8 && long > noted + 8, "\(skin)")
        }
    }

    @MainActor
    @Test func theInfoButtonFitsInTheHeadersLine() throws {
        for skin in ThemeSkin.allCases {
            let bare = try height(Nu9veSectionHeader("Salida"), skin: skin)
            #expect(try height(Nu9veSectionHeader("Salida", info: "De dónde sale cada archivo."), skin: skin) <= bare + 2, "\(skin)")
        }
    }

    @MainActor
    @Test func anEmptyStateWithATitleSaysBothInEverySkin() throws {
        for skin in ThemeSkin.allCases {
            let line = try height(Nu9veEmptyState("Abre una carpeta.", systemImage: "folder"), skin: skin)
            let both = try height(Nu9veEmptyState(title: "Sin biblioteca", message: "Abre una carpeta.", systemImage: "folder"),
                                  skin: skin)
            #expect(both > line + 10, "\(skin)")
            // Compact, it stays in one line.
            let compact = Nu9veEmptyState(verbatimTitle: "Sin biblioteca", message: String(repeating: "Abre una carpeta. ", count: 6),
                                          systemImage: "folder", compact: true)
            #expect(try height(compact, skin: skin) < 34, "\(skin)")
        }
    }

    @MainActor
    @Test func aCompactEmptyStateIsOneLine() throws {
        let compact = ImageRenderer(content: Nu9veEmptyState(verbatim: "Sin discos", systemImage: "externaldrive",
                                                             compact: true).frame(width: 300))
        let image = try #require(compact.cgImage)
        // One callout line and 4 pt above and below: well under two lines.
        #expect(image.height < Int(34 * compact.scale))
    }
}
