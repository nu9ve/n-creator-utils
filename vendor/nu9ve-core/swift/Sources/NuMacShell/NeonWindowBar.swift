#if os(macOS)
import AppKit
import Nu9vePeriod
import Nu9veTheme
import SwiftUI

// nu9ve-theme-v1 §5 and §8: the bar of a neon skin, Tokyo at night. Neon is not in the catalog (`ThemeSkin`): an app
// that has it as its own skin draws its square window with these pieces, and passes the colors.

/// The colors of a neon bar: the two ends of its gradient, the two neon colors of its rule, and the tiles of × − +.
public struct NeonBarColors: Equatable, Sendable {
    /// A tile of × − +: its fill and its sign.
    public struct Tile: Equatable, Sendable {
        public var fill: Color
        public var sign: Color

        public init(fill: Color, sign: Color) {
            self.fill = fill
            self.sign = sign
        }
    }

    /// The top of the bar's gradient.
    public var surface: Color
    /// The bottom of the bar's gradient: the window's canvas.
    public var canvas: Color
    /// The two ends of the rule under the bar.
    public var signal: Color
    /// The middle of the rule, and the glow of the rule and of the tiles.
    public var glow: Color
    public var close: Tile
    public var minimize: Tile
    public var zoom: Tile

    public init(surface: Color, canvas: Color, signal: Color, glow: Color, close: Tile, minimize: Tile, zoom: Tile) {
        self.surface = surface
        self.canvas = canvas
        self.signal = signal
        self.glow = glow
        self.close = close
        self.minimize = minimize
        self.zoom = zoom
    }

    /// From the common roles and the skin's second neon color (`glow`, usually the accent's complement): surface to
    /// canvas, a rule of `accentText` and `glow`; close in `accent`, minimize in `glow`, zoom in the ink 30 % toward the
    /// canvas, each sign black or white, whichever reads better on its tile.
    public init(_ roles: ThemeRoles, glow: ThemeColor) {
        func tile(_ fill: ThemeColor) -> Tile { Tile(fill: Self.color(fill), sign: Self.color(fill.onColor)) }
        self.init(
            surface: Self.color(roles.surface),
            canvas: Self.color(roles.canvas),
            signal: Self.color(roles.accentText),
            glow: Self.color(glow),
            close: tile(roles.accent),
            minimize: tile(glow),
            zoom: tile(roles.ink.mixed(with: roles.canvas, amount: 0.3))
        )
    }

    public func tile(_ control: PeriodWindowControl) -> Tile {
        switch control {
        case .close: return close
        case .minimize: return minimize
        case .zoom: return zoom
        }
    }

    static func color(_ c: ThemeColor) -> Color { PeriodBarColors.color(c) }
}

/// The measures of a neon bar.
public enum NeonBar {
    /// The bar's height, a little taller than a period row.
    public static let height: CGFloat = 34
    /// A tile of × − + and the cut of its corners.
    public static let tileSize: CGFloat = 14
    public static let tileCut: CGFloat = 3
    /// The space between the tiles.
    public static let tileSpacing: CGFloat = 5
}

/// The bar's background: the surface fading to the canvas, and a glowing rule of the two neon colors at the bottom.
/// Also a skin card's preview strip in Ajustes. Only a drawing.
public struct NeonBarBackground: View {
    let colors: NeonBarColors

    public init(colors: NeonBarColors) {
        self.colors = colors
    }

    public var body: some View {
        LinearGradient(colors: [colors.surface, colors.canvas], startPoint: .top, endPoint: .bottom)
            .overlay(alignment: .bottom) {
                LinearGradient(colors: [colors.signal, colors.glow, colors.signal], startPoint: .leading, endPoint: .trailing)
                    .frame(height: 1)
                    .shadow(color: colors.glow, radius: 4)
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// × − + as small chamfered tiles that glow, with the system's signs always visible (nu9ve-theme-v1 §8). They act
/// like `PeriodWindowControls`: without `window`, on the window they are in.
public struct NeonWindowControls: View {
    let colors: NeonBarColors
    let zoomEnabled: Bool
    let window: (@MainActor () -> NSWindow?)?
    @State private var handle = WindowHandle()

    /// A window people cannot resize passes `zoomEnabled` false: + stays visible and dimmed. `window` is read on each
    /// click, so the controls never hold it; an app with a `WindowShellState` passes `{ shell.window }`.
    public init(colors: NeonBarColors, zoomEnabled: Bool = true, window: (@MainActor () -> NSWindow?)? = nil) {
        self.colors = colors
        self.zoomEnabled = zoomEnabled
        self.window = window
    }

    public var body: some View {
        HStack(spacing: NeonBar.tileSpacing) {
            ForEach(PeriodWindowControl.allCases, id: \.self) { control in
                let enabled = control != .zoom || zoomEnabled
                Button {
                    guard let target = window?() ?? handle.window else { return }
                    control.perform(on: target, option: NSEvent.modifierFlags.contains(.option))
                } label: {
                    NeonControlTile(control: control, colors: colors).contentShape(Rectangle()).opacity(enabled ? 1 : 0.4)
                }
                .buttonStyle(.plain)
                .disabled(!enabled)
                .accessibilityLabel(Text(LocalizedStringKey(control.label)))
                .help(Text(LocalizedStringKey(control.help)))
            }
        }
        .background(WindowHandleReader(handle: handle))
    }
}

/// One tile of × − +, without its action: for previews.
public struct NeonControlTile: View {
    let control: PeriodWindowControl
    let colors: NeonBarColors

    public init(control: PeriodWindowControl, colors: NeonBarColors) {
        self.control = control
        self.colors = colors
    }

    public var body: some View {
        let tile = colors.tile(control)
        Image(systemName: control.symbol).font(.system(size: 7, weight: .black))
            .foregroundStyle(tile.sign)
            .frame(width: NeonBar.tileSize, height: NeonBar.tileSize)
            .background(tile.fill, in: ChamferedRectangle(cut: NeonBar.tileCut))
            .shadow(color: colors.glow, radius: 3)
    }
}

/// A neon window's bar: one row, × − + at the left with the era's inset, then the app's `content` (its mark and name,
/// navigation and actions), on `NeonBarBackground`. The bar is a drag area, double click included. Keep its height
/// (`NeonBar.height` by default) above the content.
///
/// The content gets no margins of its own: the bar leaves `PeriodEra.inset` at both ends and `spacing` after × − +.
public struct NeonWindowBar<Content: View>: View {
    let colors: NeonBarColors
    let height: CGFloat
    let spacing: CGFloat
    let zoomEnabled: Bool
    let window: (@MainActor () -> NSWindow?)?
    let content: Content

    public init(
        colors: NeonBarColors,
        height: CGFloat = NeonBar.height,
        spacing: CGFloat = 6,
        zoomEnabled: Bool = true,
        window: (@MainActor () -> NSWindow?)? = nil,
        @ViewBuilder content: () -> Content
    ) {
        self.colors = colors
        self.height = height
        self.spacing = spacing
        self.zoomEnabled = zoomEnabled
        self.window = window
        self.content = content()
    }

    public var body: some View {
        HStack(spacing: spacing) {
            NeonWindowControls(colors: colors, zoomEnabled: zoomEnabled, window: window)
            content
        }
        .padding(.horizontal, PeriodEra.inset)
        .frame(height: height)
        .background(NeonBarBackground(colors: colors))
        .background(TitleBarDragArea())
        .accessibilityElement(children: .contain)
    }
}
#endif
