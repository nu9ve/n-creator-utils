#if os(macOS)
import AppKit
import Nu9veTheme
import NuMacShell
import SwiftUI
import Testing

@Suite("Neon window bar")
@MainActor
struct NeonWindowBarTests {
    private let roles = ThemeRoles(skin: .terminal, dark: true, base: ThemeColor(0.95, 0.2, 0.6))
    private let glow = ThemeColor(0.1, 0.9, 0.95)

    private func color(_ c: ThemeColor) -> Color { Color(.sRGB, red: c.red, green: c.green, blue: c.blue, opacity: 1) }

    @Test func colorsComeFromTheRolesAndTheGlow() {
        let colors = NeonBarColors(roles, glow: glow)
        #expect(colors.surface == color(roles.surface))
        #expect(colors.canvas == color(roles.canvas))
        #expect(colors.signal == color(roles.accentText))
        #expect(colors.glow == color(glow))
        #expect(colors.tile(.close) == .init(fill: color(roles.accent), sign: color(roles.accent.onColor)))
        #expect(colors.tile(.minimize) == .init(fill: color(glow), sign: color(glow.onColor)))
        let zoom = roles.ink.mixed(with: roles.canvas, amount: 0.3)
        #expect(colors.tile(.zoom) == .init(fill: color(zoom), sign: color(zoom.onColor)))
    }

    @Test func rendersTheBarAtItsHeight() throws {
        let bar = NeonWindowBar(colors: NeonBarColors(roles, glow: glow)) {
            Text(verbatim: "Ventana")
            Spacer(minLength: 0)
        }
        .frame(width: 320)
        let image = try #require(ImageRenderer(content: bar).nsImage)
        #expect(image.size == CGSize(width: 320, height: NeonBar.height))
    }

    @Test func controlsAreThreeTilesWide() throws {
        let controls = NeonWindowControls(colors: NeonBarColors(roles, glow: glow), zoomEnabled: false)
        let image = try #require(ImageRenderer(content: controls).nsImage)
        #expect(image.size.width == 3 * NeonBar.tileSize + 2 * NeonBar.tileSpacing)
        #expect(image.size.height == NeonBar.tileSize)
    }

    @Test func backgroundFillsWhatItIsGiven() throws {
        let strip = NeonBarBackground(colors: NeonBarColors(roles, glow: glow)).frame(width: 150, height: 22)
        let image = try #require(ImageRenderer(content: strip).nsImage)
        #expect(image.size == CGSize(width: 150, height: 22))
    }
}
#endif
