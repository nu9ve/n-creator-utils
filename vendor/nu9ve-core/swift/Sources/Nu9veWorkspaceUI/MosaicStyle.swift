#if os(macOS)
import Nu9veTheme
import NuMacShell
import SwiftUI

// nu9ve-workspace-v1 §7: the skin paints the panels' chrome. No view here asks which skin is on (theme §1): they
// read `MosaicStyle` from the environment, which comes from the roles and the skin (`SkinSurface`), or from the app
// when it already resolves its own colors.

/// The colors and measures of the mosaic's chrome: dividers, panel frames, their headers and the focus.
public struct MosaicStyle: Equatable, Sendable {
    /// Dividers, frames and the header's rule (`line`, with the skin's opacity).
    public var line: Color
    /// A divider under the pointer or being dragged.
    public var hover: Color
    /// The focused panel's frame and the hint of a drop.
    public var focus: Color
    /// A panel's fill (`surface`).
    public var surface: Color
    /// Its header's fill (`raised`, or `surface` for a flat header).
    public var header: Color
    public var ink: Color
    public var muted: Color
    /// The frame's and the rules' width.
    public var lineWidth: Double
    /// The panel's corner (`ThemeSkin.panelRadius`).
    public var radius: Double

    public init(line: Color, hover: Color, focus: Color, surface: Color, header: Color, ink: Color, muted: Color,
                lineWidth: Double = 1, radius: Double = 10) {
        self.line = line
        self.hover = hover
        self.focus = focus
        self.surface = surface
        self.header = header
        self.ink = ink
        self.muted = muted
        self.lineWidth = lineWidth
        self.radius = radius
    }

    /// From a catalog skin and its roles (theme §2): `line` with the skin's opacity, the accent as text for the focus
    /// and the hover, `surface` for the panel and its header, and the skin's panel radius.
    public init(skin: ThemeSkin, roles: ThemeRoles) {
        let opacity = roles.dark ? skin.lineOpacity.dark : skin.lineOpacity.light
        self.init(
            line: Self.color(roles.line).opacity(opacity),
            hover: Self.color(roles.accentText).opacity(0.6),
            focus: Self.color(roles.accentText).opacity(0.7),
            surface: Self.color(roles.surface),
            header: Self.color(roles.surface),
            ink: Self.color(roles.ink),
            muted: Self.color(roles.muted),
            lineWidth: 1,
            radius: skin.panelRadius)
    }

    /// From the surface the app put at the root for its bar (`\.skinSurface`): the same lines and accent, so the
    /// panels change with the skin and the mode as the navigation does.
    public init(surface: SkinSurface) {
        let radius: Double = switch surface.style {
        case .glass: 10
        case .gothic: 2
        case .classicMac, .win9x, .terminal: 0
        }
        self.init(
            line: surface.line, hover: surface.accent.opacity(0.6), focus: surface.accent.opacity(0.7),
            surface: surface.surface, header: surface.surface, ink: surface.ink, muted: surface.ink.opacity(0.65),
            lineWidth: 1, radius: radius)
    }

    /// Without a theme: the system's colors.
    public static let system = MosaicStyle(
        line: Color(nsColor: .separatorColor), hover: Color.accentColor.opacity(0.6),
        focus: Color.accentColor.opacity(0.7), surface: Color(nsColor: .controlBackgroundColor),
        header: Color(nsColor: .controlBackgroundColor), ink: .primary, muted: .secondary)

    static func color(_ c: ThemeColor) -> Color { Color(.sRGB, red: c.red, green: c.green, blue: c.blue, opacity: 1) }
}

extension EnvironmentValues {
    /// The mosaic's style. Nil: the one of `\.skinSurface`, or the system's.
    @Entry public var mosaicStyle: MosaicStyle?
}

/// Reads the style the way every view of the module does.
struct ResolvedMosaicStyle: DynamicProperty {
    @Environment(\.mosaicStyle) private var style
    @Environment(\.skinSurface) private var surface

    var wrappedValue: MosaicStyle { style ?? surface.map(MosaicStyle.init(surface:)) ?? .system }
}
#endif
