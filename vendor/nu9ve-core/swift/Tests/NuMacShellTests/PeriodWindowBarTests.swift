#if os(macOS)
import AppKit
import Nu9veTheme
@testable import NuMacShell
import SwiftUI
import Testing

@Suite("Period window bar")
@MainActor
struct PeriodWindowBarTests {
    private let colors = PeriodBarColors(ThemeRoles(skin: .win9x, dark: false, base: ThemeColor(0.2, 0.4, 0.9)))

    @Test func onlyTheThreeCommonsAreEras() {
        #expect(ThemeSkin.commons.compactMap(PeriodEra.init) == PeriodEra.allCases)
        #expect(PeriodEra(.glass) == nil)
        #expect(PeriodEra(.gothic) == nil)
        for era in PeriodEra.allCases { #expect(PeriodEra(era.skin) == era) }
    }

    /// The catalog's measures (nu9ve-theme-v1 §5): Terminal carries its controls in the row.
    @Test func heightsComeFromTheCatalog() {
        #expect(PeriodEra.classicMac.height == 50)
        #expect(PeriodEra.win9x.height == 52)
        #expect(PeriodEra.terminal.captionHeight == 0)
        #expect(PeriodEra.terminal.height == 30)
    }

    @Test func controlsKeepTheOrderAndSignsOfMacOS() {
        #expect(PeriodWindowControl.allCases == [.close, .minimize, .zoom])
        #expect(PeriodWindowControl.allCases.map(\.sign) == ["×", "−", "+"])
        #expect(PeriodWindowControl.allCases.map(\.label) == ["Cerrar ventana", "Minimizar ventana", "Ampliar ventana"])
    }

    /// The Windows 9x caption keeps white text readable, whatever the seed.
    @Test func theWin9xCaptionReadsWhiteText() {
        for seed in [ThemeColor.white, ThemeColor(1, 1, 0), ThemeColor.gray(0.5), ThemeColor(0.02, 0.02, 0.02)] {
            let ends = [seed.mixed(with: .black, amount: 0.55), seed.mixed(with: .black, amount: 0.15)]
                .map { $0.readable(on: [.white], minimum: 4.5) }
            for end in ends { #expect(end.contrast(with: .white) >= 4.5, "\(seed.hex)") }
            #expect(PeriodBarColors.win9xCaption(seed: seed).count == 2)
        }
    }

    private func squareWindow() -> ShellWindow {
        let window = ShellWindow(
            contentRect: NSRect(x: 200, y: 200, width: 900, height: 600),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: true
        )
        window.isReleasedWhenClosed = false
        window.contentView = NSView(frame: NSRect(x: 0, y: 0, width: 900, height: 600))
        return window
    }

    /// The window must not move when the title bar comes and goes. In an app AppKit kept the
    /// content rect instead; this process does not reproduce that drift, so the test only guards
    /// the result, not the cause.
    @Test func changingTheTitleBarKeepsTheFrame() {
        let window = squareWindow()
        let frame = window.frame
        window.usesSquareCorners = true
        #expect(window.frame == frame)
        window.usesSquareCorners = false
        #expect(window.frame == frame)
    }

    @Test func theControlsActOnTheirWindow() {
        let window = squareWindow()
        window.usesSquareCorners = true
        window.orderFront(nil)
        PeriodWindowControl.close.perform(on: window, option: false)
        #expect(!window.isVisible)
    }

    /// Each era lays out with and without its row, and the bar takes the height it announces.
    @Test func everyEraLaysOut() {
        for era in PeriodEra.allCases {
            for showsRow in [true, false] {
                let bar = PeriodWindowBar(title: "Documento", era: era, colors: colors, zoomEnabled: showsRow, showsRow: showsRow) {
                    Text(verbatim: "fila").frame(maxWidth: .infinity)
                }
                let host = NSHostingView(rootView: bar.frame(width: 800))
                host.layoutSubtreeIfNeeded()
                let expected = showsRow || era.captionHeight == 0 ? era.height : era.captionHeight
                #expect(host.fittingSize.height == expected, "\(era) showsRow \(showsRow)")
            }
        }
    }

    /// With `singleRow`, Macintosh and Windows 9x take one row on the caption; Terminal's bar is one row already.
    @Test func singleRowLaysOutAtItsHeight() {
        #expect(PeriodEra.classicMac.singleRowHeight == 34)
        #expect(PeriodEra.win9x.singleRowHeight == 34)
        #expect(PeriodEra.terminal.singleRowHeight == PeriodEra.terminal.height)
        for era in PeriodEra.allCases {
            let bar = PeriodWindowBar(title: "Documento", era: era, colors: colors, singleRow: true) {
                HStack {
                    Text(verbatim: "app").periodClearing()
                    Spacer()
                    Text(verbatim: "acciones").periodPlate()
                }
            }
            let host = NSHostingView(rootView: bar.frame(width: 800))
            host.layoutSubtreeIfNeeded()
            #expect(host.fittingSize.height == era.singleRowHeight, "\(era)")
        }
        // Without its row, the caption alone, as before: singleRow needs a row to put on it.
        let captionOnly = PeriodWindowBar(title: "Acerca de", era: .win9x, colors: colors, showsRow: false, singleRow: true) {
            EmptyView()
        }
        let host = NSHostingView(rootView: captionOnly.frame(width: 400))
        host.layoutSubtreeIfNeeded()
        #expect(host.fittingSize.height == PeriodEra.win9x.captionHeight)
    }

    /// Windows 9x: on the one row a plate holds a whole 24 pt item with its margin, and the navigation inside it
    /// draws no container of its own, so the selector has one panel and one edge.
    @Test func win9xNavigationIsOneSelector() throws {
        let surface = SkinSurface(style: .win9x, canvas: .red, surface: .red, ink: .black, line: .gray, accent: .blue,
                                  accentSoft: .green, pillRadius: 0)
        func bitmap(plated: Bool, bare: Bool) throws -> NSBitmapImageRep {
            let items = Color.clear.frame(width: 60, height: 24).padding(2)
            let group = Group { if bare { items } else { items.navigationSurface(glass: false) } }.environment(\.skinSurface, surface)
            let placement = PeriodBarPlacement(era: .win9x, colors: colors, onCaption: plated,
                                               plateHeight: PeriodBarPlacement.singleRowPlateHeight)
            let view = group.periodPlate().environment(\.periodBarPlacement, placement)
            return NSBitmapImageRep(cgImage: try #require(ImageRenderer(content: view).cgImage))
        }
        let plated = try bitmap(plated: true, bare: false), bare = try bitmap(plated: true, bare: true)
        #expect(plated.pixelsHigh == 28)
        #expect(plated.pixelsWide == 76)
        #expect(plated.representation(using: .png, properties: [:]) == bare.representation(using: .png, properties: [:]))
        // Without a plate around it, the surface still draws its own.
        let alone = try bitmap(plated: false, bare: false)
        #expect(alone.representation(using: .png, properties: [:]) != (try bitmap(plated: false, bare: true)).representation(using: .png, properties: [:]))
    }

    /// The app's actions slot keeps every height, in one row and in two, and is on the caption.
    @Test func actionsKeepTheHeights() {
        for era in PeriodEra.allCases {
            for singleRow in [true, false] {
                let bar = PeriodWindowBar(title: "Documento", era: era, colors: colors, singleRow: singleRow) {
                    Text(verbatim: "pestañas").periodPlate()
                } actions: {
                    Button("Ajustes") {}
                }
                let host = NSHostingView(rootView: bar.frame(width: 800))
                host.layoutSubtreeIfNeeded()
                let expected = singleRow ? era.singleRowHeight : era.height
                #expect(host.fittingSize.height == expected, "\(era) singleRow \(singleRow)")
            }
        }
    }

    /// Windows 9x's face is the era's canvas: silver and black in the original, the user's tint with «Con tu color».
    @Test func win9xFaceFollowsTheEra() {
        let seed = ThemeColor(0.2, 0.4, 0.9)
        let original = PeriodBarColors(ThemeRoles(skin: .win9x, dark: false, base: seed))
        #expect(original.face == PeriodBarColors.silver)
        #expect(original.faceInk == PeriodBarColors.color(.black))
        let tinted = PeriodBarColors(ThemeRoles(skin: .win9x, dark: true, base: seed, era: .tinted))
        #expect(tinted.face != PeriodBarColors.silver)
        // An app that builds its colors by hand keeps the silver face and draws Macintosh's lines with its ink.
        let manual = PeriodBarColors(canvas: .white, surface: .white, ink: .black, accent: .blue, caption: [.blue, .blue])
        #expect(manual.face == PeriodBarColors.silver)
        #expect(manual.rule == .black)
    }

    /// nu9ve-theme-v1 §5: the bevel's highlight and light shadow are the roles' `raised` and `line`. White and gray 128
    /// in the original era; with «Con tu color» they carry the user's color, in both modes, and keep the bevel's order.
    @Test func win9xBevelFollowsTheEra() {
        let seed = ThemeColor(0.2, 0.4, 0.9)
        let originalRoles = ThemeRoles(skin: .win9x, dark: false, base: seed)
        #expect(originalRoles.raised == .white)
        #expect(originalRoles.line == .gray(128 / 255))
        for dark in [false, true] {
            let roles = ThemeRoles(skin: .win9x, dark: dark, base: seed, era: .tinted)
            let bevel = Win9xBevel.Palette(roles)
            #expect(bevel.face == PeriodBarColors.color(roles.canvas))
            #expect(bevel.highlight == PeriodBarColors.color(roles.raised))
            #expect(bevel.lightShadow == PeriodBarColors.color(roles.line))
            #expect(bevel.highlight != Win9xBevel.highlight)
            #expect(roles.raised.luminance > roles.canvas.luminance && roles.line.luminance < roles.canvas.luminance)
            #expect(PeriodBarColors(roles).bevel == bevel, "The bar's controls and panels use the same bevel")
        }
        // Built by hand, or with no palette in the environment, the bevel is the classic silver one.
        let manual = PeriodBarColors(canvas: .white, surface: .white, ink: .black, accent: .blue, caption: [.blue, .blue])
        #expect(manual.bevel == .original)
        #expect(EnvironmentValues().win9xBevel == .original)
    }

    /// Macintosh's lines are the roles' `line`: black in the original era, the user's color with «Con tu color».
    @Test func macintoshLinesCarryTheColor() {
        let seed = ThemeColor(0.85, 0.35, 0.2)
        let original = PeriodBarColors(ThemeRoles(skin: .classicMac, dark: false, base: seed))
        #expect(original.rule == PeriodBarColors.color(.black))
        let tintedRoles = ThemeRoles(skin: .classicMac, dark: false, base: seed, era: .tinted)
        #expect(PeriodBarColors(tintedRoles).rule == PeriodBarColors.color(tintedRoles.line))
        #expect(tintedRoles.line != tintedRoles.ink)
        for dark in [false, true] {
            let roles = ThemeRoles(skin: .classicMac, dark: dark, base: seed, era: .tinted)
            #expect(min(roles.line.contrast(with: roles.canvas), roles.line.contrast(with: roles.surface)) >= 3)
        }
        // Macintosh with your color starts light, the opposite of Terminal.
        #expect(ThemeSkin.classicMac.defaultDark(era: .tinted) == false)
        #expect(ThemeSkin.classicMac.defaultDark(era: .original) == false)
        #expect(ThemeSkin.win9x.defaultDark(era: .tinted) == nil)
        #expect(ThemeSkin.terminal.defaultDark(era: .tinted) == true)
        #expect(ThemeSkin.glass.defaultDark(era: .tinted) == nil)
    }

    /// Outside a bar's row the modifiers change nothing.
    @Test func platesOutsideABarAreNoOps() {
        let plain = NSHostingView(rootView: Text(verbatim: "x").fixedSize())
        let plated = NSHostingView(rootView: Text(verbatim: "x").periodPlate().periodClearing().fixedSize())
        plain.layoutSubtreeIfNeeded()
        plated.layoutSubtreeIfNeeded()
        #expect(plain.fittingSize == plated.fittingSize)
    }
}
#endif

@Suite("Skin surface")
@MainActor
struct SkinSurfaceTests {
    /// nu9ve-theme-v1 §8: each catalog skin keeps its style, its pill radius and its line opacity for the mode.
    @Test func comesFromTheSkinAndItsMode() {
        for skin in ThemeSkin.allCases {
            for dark in [false, true] {
                let roles = ThemeRoles(skin: skin, dark: dark, base: ThemeColor(0.2, 0.4, 0.9))
                let surface = SkinSurface(skin: skin, roles: roles)
                #expect(surface.style.rawValue == skin.rawValue)
                #expect(surface.pillRadius == skin.pillRadius)
                let opacity = dark ? skin.lineOpacity.dark : skin.lineOpacity.light
                #expect(surface.line == PeriodBarColors.color(roles.line).opacity(opacity))
            }
        }
        #expect(SkinSurface.Style.allCases.map(\.rawValue) == ThemeSkin.allCases.map(\.rawValue))
    }

    /// The bars draw with and without a mark, in every era and both shapes of the bar.
    @Test func barsDrawWithTheMark() {
        for era in PeriodEra.allCases {
            let colors = PeriodBarColors(ThemeRoles(skin: era.skin, dark: false, base: ThemeColor(0.2, 0.4, 0.9)))
            for single in [false, true] {
                for withMark in [false, true] {
                    let bar = PeriodWindowBar(title: "app", era: era, colors: colors, showsRow: single, singleRow: single) {
                        Text("row").navigationItem(selected: true).navigationSurface(glass: false)
                    }
                    .environment(\.skinSurface, SkinSurface(skin: era.skin, roles: ThemeRoles(skin: era.skin, dark: false, base: ThemeColor(0.2, 0.4, 0.9))))
                    .environment(\.windowMark, withMark ? AnyView(Circle()) : nil)
                    .frame(width: 600, height: era.height)
                    #expect(ImageRenderer(content: bar).nsImage != nil)
                }
            }
        }
    }
}
